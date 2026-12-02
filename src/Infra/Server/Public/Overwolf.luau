--[[
    The Gamebeast SDK is Copyright © 2023 Gamebeast, Inc. to present.
    All rights reserved.

    Overwolf.luau

    Description:
        Public API module for Overwolf Service. Lets an experience reward players launched into it
        by an Overwolf launcher, for their daily streak and season pass days, from rewards its team
        defines in a Gamebeast config.

--]]

--= Root =--
local Overwolf = { }

--= Roblox Services =--

--= Dependencies =--

local Types = require(script.Parent.Parent.Parent.Types) ---@module Types
local InternalOverwolf = require(script.Parent.Parent.Modules.InternalOverwolf) ---@module InternalOverwolf

--= Types =--

type OverwolfLaunchData = Types.OverwolfLaunchData
type OverwolfReward = Types.OverwolfReward

--= API Functions =--

--[[
    Calls `handler(player, reward, launchData)` once for each reward a player's Overwolf launch earns,
    including for players already in the server. The launcher sends a streak day and/or a season pass
    day, and each is looked up in its reward config, by default the "Overwolf" config at
    `streak.<day>` and `seasonPass.<day>`. `reward.config` is whatever you put there. Days with no
    entry don't call it.

    A season pass day is the player's progress across every game in the pass, so every season pass
    entry up to it is offered, lowest first: rewards unlocked while they played other games are
    claimed the next time they play this one. A streak day only offers that day's entry.

    The SDK records what it has granted, so the handler only has to grant. A relaunch the same day
    doesn't call it again. A lower streak day (a reset) or a season pass day below one already granted
    (a new season) starts over. If the handler errors or returns false, the reward isn't recorded and
    is offered again on the player's next launch. Connect one handler, when the server starts.
]]
function Overwolf:OnReward(handler : (player : Player, reward : OverwolfReward, launchData : OverwolfLaunchData) -> boolean?) : RBXScriptConnection
    assert(type(handler) == "function", "Overwolf:OnReward expects a handler function.")
    return InternalOverwolf:OnReward(handler)
end

--[[
    Yields until the player's launch data has been read and configs have loaded, then returns the
    rewards its days look up to (see OnReward). Empty if they weren't launched by an Overwolf
    launcher. It doesn't check or record what's been granted, so grant through OnReward.
]]
function Overwolf:GetRewardsAsync(player : Player) : { OverwolfReward }
    return InternalOverwolf:GetRewardsAsync(player)
end

--[[
    Points a reward kind at a different config path, for when the defaults don't suit. The day is
    added to the end of the path: `{ "Events", "dailyStreak" }` looks streak day 3 up at
    `Events.dailyStreak.3`. Kinds left out keep their path. Call it before rewards come in.
]]
function Overwolf:SetRewardConfigPaths(paths : Types.OverwolfRewardConfigPaths)
    InternalOverwolf:SetRewardConfigPaths(paths)
end

--[[
    Calls `callback(player, launchData)` once for every player launched by an Overwolf launcher,
    including players already in the server, whether or not their launch earns a reward. For rewards,
    use OnReward.
]]
function Overwolf:OnLaunchData(callback : (player : Player, launchData : OverwolfLaunchData) -> ()) : RBXScriptConnection
    assert(type(callback) == "function", "Overwolf:OnLaunchData expects a callback function.")
    return InternalOverwolf:OnLaunchData(callback)
end

--[[
    Yields until the player's launch data has been read (a few seconds at most after they join), then
    returns it, or nil if the player wasn't launched by an Overwolf launcher.
]]
function Overwolf:GetLaunchDataAsync(player : Player) : OverwolfLaunchData?
    return InternalOverwolf:GetLaunchDataAsync(player)
end

--[[
    Studio only. Studio never has launch data, so this treats the player as launched by an Overwolf
    launcher with the given days, firing OnLaunchData and OnReward callbacks:
    `Overwolf:SimulateLaunchData(player, { streak = 3, seasonPass = 5 })`.
]]
function Overwolf:SimulateLaunchData(player : Player, launchData : { [string] : any }?)
    InternalOverwolf:SimulateLaunchData(player, launchData)
end

--= Return Module =--
return Overwolf
