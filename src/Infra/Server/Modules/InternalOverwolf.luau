--[[
    The Gamebeast SDK is Copyright © 2023 Gamebeast, Inc. to present.
    All rights reserved.

    InternalOverwolf.luau

    Description:
        Picks out players launched into the experience by an Overwolf launcher, from the launch data
        the launcher puts on the deep link (`roblox://placeId=<id>&launchData=<base64 JSON>`).
        LaunchDataResolver decodes it; this module keeps the Overwolf launches and hands them to
        the developer's callbacks.

        The launcher sends `{ source = "o", st = <day>?, sp = <day>?, MUIDV2 = <id>? }`:
        - st: the streak day this launch earns, on the streak experience's own links only
        - sp: the season pass day this launch earns, on every link while a season is live
        - MUIDV2: the launcher's machine id
        Launchers from before that format send `{ source = "overwolf", placeId, streak? }`.

        Each day is looked up in a config the game's team defines (by default the "Overwolf" config,
        at `streak.<day>` and `seasonPass.<day>`), and whatever they put there is handed to
        OnReward callbacks.

--]]

--= Root =--
local InternalOverwolf = { }

--= Roblox Services =--

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

--= Dependencies =--

local Types = require(script.Parent.Parent.Parent.Types) ---@module Types
local Utilities = require(script.Parent.Utilities) ---@module Utilities
local Signal = require(script.Parent.Parent.Parent.Shared.Modules.Signal) ---@module Signal
local ServerGate = require(script.Parent.ServerGate) ---@module ServerGate
local LaunchDataResolver = require(script.Parent.LaunchDataResolver) ---@module LaunchDataResolver
local InternalConfigs = require(script.Parent.InternalConfigs) ---@module InternalConfigs

--= Types =--

type OverwolfLaunchData = Types.OverwolfLaunchData
type OverwolfReward = Types.OverwolfReward
type OverwolfRewardKind = Types.OverwolfRewardKind

--= Object References =--

-- Fires (player, launchData) for each Overwolf launch
local LaunchDataSignal = Signal.new()
-- Fires (player) once a player's launch data has been read, Overwolf or not
local ResolvedSignal = Signal.new()

--= Constants =--

-- "o" from current launchers, "overwolf" from launchers before APLAT-5109
local OVERWOLF_SOURCES = { o = true, overwolf = true }
-- LaunchDataResolver retries for up to 5 seconds, so this only trips if the player leaves first
local RESOLVE_TIMEOUT = 15

-- Reward kinds in the order OnReward reports them, with the launch data keys that carry their day
local REWARD_KINDS = { "streak", "seasonPass" } :: { OverwolfRewardKind }
local DAY_KEYS = {
    streak = { "st", "streak" },
    seasonPass = { "sp" },
} :: { [OverwolfRewardKind] : { string } }

local DEFAULT_REWARD_CONFIG_PATHS = {
    streak = { "Overwolf", "streak" },
    seasonPass = { "Overwolf", "seasonPass" },
} :: { [OverwolfRewardKind] : { string } }

--= Variables =--

local LaunchDataByPlayer = {} :: { [Player] : OverwolfLaunchData }
local ResolvedPlayers = {} :: { [Player] : boolean }
local RewardConfigPaths = table.clone(DEFAULT_REWARD_CONFIG_PATHS)
-- Config identifiers already warned about, so a missing config warns once per server
local WarnedMissingConfigs = {} :: { [string] : boolean }

--= Internal Functions =--

local function DeepCopy<T>(value : T) : T
    if type(value) ~= "table" then
        return value
    end

    local copy = {}
    for key, child in value :: any do
        copy[key] = DeepCopy(child)
    end
    return copy :: any
end

-- A whole number of days from 1 up, or nil. Anyone can put launch data on a link, so it's checked
local function ToDay(value : any, key : string) : number?
    if value == nil then
        return nil
    end

    local day = tonumber(value)
    if day and day >= 1 and day % 1 == 0 and day ~= math.huge then
        return day
    end

    Utilities.GBWarn(`Ignoring invalid Overwolf "{key}" day in launch data: {tostring(value)}`)
    return nil
end

local function SetLaunchData(player : Player, launchData : OverwolfLaunchData?)
    if launchData then
        LaunchDataByPlayer[player] = launchData
    end

    ResolvedPlayers[player] = true
    ResolvedSignal:Fire(player)

    if launchData then
        LaunchDataSignal:Fire(player, launchData)
    end
end

local function ValidatePath(path : any, kind : string) : { string }
    if type(path) == "string" then
        path = { path }
    end

    assert(type(path) == "table" and #path >= 1, `The Overwolf {kind} reward config path must be a config name or a list of path segments.`)
    for _, segment in path do
        assert(type(segment) == "string", `The Overwolf {kind} reward config path must only contain strings.`)
    end

    return table.clone(path)
end

--= API Functions =--

--[[
    Returns the Overwolf launch data in a decoded `launchData` value, or nil if it didn't come from
    an Overwolf launcher. Days that aren't whole numbers from 1 up are dropped rather than passed on.
]]
function InternalOverwolf:Normalize(launchData : any) : OverwolfLaunchData?
    if type(launchData) ~= "table" or not OVERWOLF_SOURCES[launchData.source] then
        return nil
    end

    local normalized = {
        source = "overwolf",
        raw = DeepCopy(launchData),
    } :: OverwolfLaunchData

    for _, kind in REWARD_KINDS do
        for _, key in DAY_KEYS[kind] do
            if launchData[key] ~= nil then
                normalized[kind] = ToDay(launchData[key], key)
                break
            end
        end
    end

    return normalized
end

function InternalOverwolf:SetRewardConfigPaths(paths : { streak : (string | { string })?, seasonPass : (string | { string })? })
    assert(type(paths) == "table", "Overwolf:SetRewardConfigPaths expects a table of paths.")

    local validated = {}
    for kind, path in paths do
        assert(DEFAULT_REWARD_CONFIG_PATHS[kind], `"{tostring(kind)}" is not an Overwolf reward kind. Expected "streak" or "seasonPass".`)
        validated[kind] = ValidatePath(path, kind)
    end

    for kind, path in validated do
        RewardConfigPaths[kind] = path
    end
end

function InternalOverwolf:GetRewardConfigPath(kind : OverwolfRewardKind) : { string }
    return table.clone(RewardConfigPaths[kind])
end

--[[
    Looks up each day in the launch data in its reward config, for this player (so experiments
    apply). Days with no entry in the config are left out. Yields until configs have loaded.
]]
function InternalOverwolf:GetRewards(player : Player, launchData : OverwolfLaunchData) : { OverwolfReward }
    local rewards = {}

    for _, kind in REWARD_KINDS do
        local day = launchData[kind]
        if not day then
            continue
        end

        local path = table.clone(RewardConfigPaths[kind])
        InternalConfigs:WaitForConfigsReady()

        if not InternalConfigs:HasConfig(path[1]) then
            if not WarnedMissingConfigs[path[1]] then
                WarnedMissingConfigs[path[1]] = true
                Utilities.GBWarn(`An Overwolf {kind} day arrived, but there's no "{path[1]}" config to look its reward up in. Create it in the Gamebeast dashboard, or point Overwolf:SetRewardConfigPaths at yours.`)
            end
            continue
        end

        table.insert(path, tostring(day))
        local config = InternalConfigs:Get(player, path)
        if config ~= nil then
            table.insert(rewards, {
                kind = kind,
                day = day,
                config = DeepCopy(config),
            })
        end
    end

    return rewards
end

function InternalOverwolf:OnLaunchData(callback : (player : Player, launchData : OverwolfLaunchData) -> ()) : RBXScriptConnection
    local connection = LaunchDataSignal:Connect(callback)

    -- Players whose launch data came in before this was connected
    for player, launchData in LaunchDataByPlayer do
        if player.Parent then
            task.spawn(callback, player, DeepCopy(launchData))
        end
    end

    return connection
end

function InternalOverwolf:OnReward(callback : (player : Player, reward : OverwolfReward, launchData : OverwolfLaunchData) -> ()) : RBXScriptConnection
    local connection
    connection = self:OnLaunchData(function(player : Player, launchData : OverwolfLaunchData)
        for _, reward in self:GetRewards(player, launchData) do
            -- Config lookups can yield, so the callback may have been disconnected or the player left.
            -- `connection` is still nil while OnLaunchData replays players already in the server.
            if (connection and not connection.Connected) or not player.Parent then
                return
            end

            task.spawn(callback, player, reward, DeepCopy(launchData))
        end
    end)

    return connection
end

function InternalOverwolf:GetLaunchDataAsync(player : Player) : OverwolfLaunchData?
    if not ResolvedPlayers[player] then
        local thread = coroutine.running()
        local finished = false
        local connection

        local function finish()
            if finished then
                return
            end

            finished = true
            connection:Disconnect()
            task.spawn(thread)
        end

        connection = ResolvedSignal:Connect(function(resolvedPlayer : Player)
            if resolvedPlayer == player then
                finish()
            end
        end)
        task.delay(RESOLVE_TIMEOUT, finish)

        coroutine.yield()
    end

    return DeepCopy(LaunchDataByPlayer[player])
end

function InternalOverwolf:GetRewardsAsync(player : Player) : { OverwolfReward }
    local launchData = self:GetLaunchDataAsync(player)
    if not launchData then
        return {}
    end

    return self:GetRewards(player, launchData)
end

function InternalOverwolf:SimulateLaunchData(player : Player, launchData : { [string] : any }?)
    assert(RunService:IsStudio(), "Overwolf:SimulateLaunchData can only be used in Studio.")
    assert(typeof(player) == "Instance" and player:IsA("Player"), "Overwolf:SimulateLaunchData expects a Player.")

    -- Takes the friendly names (`streak`, `seasonPass`) or the launcher's (`st`, `sp`)
    local simulated = DeepCopy(launchData or {}) :: { [string] : any }
    simulated.source = "o"
    if simulated.seasonPass ~= nil and simulated.sp == nil then
        simulated.sp = simulated.seasonPass
    end
    simulated.seasonPass = nil

    SetLaunchData(player, self:Normalize(simulated))
end

--= Initializers =--
function InternalOverwolf:Init()
    Utilities:OnPlayerAdded(function(player : Player)
        LaunchDataResolver:OnResolved(player, function(launchData)
            -- A simulated launch in Studio wins over the empty real one
            if ResolvedPlayers[player] or not player:IsDescendantOf(Players) then
                return
            end

            SetLaunchData(player, self:Normalize(launchData))
        end)
    end)

    ServerGate:OnPlayerRemoved(function(player : Player)
        LaunchDataByPlayer[player] = nil
        ResolvedPlayers[player] = nil
    end)
end

--= Return Module =--
return InternalOverwolf
