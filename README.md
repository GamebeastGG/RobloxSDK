# [Gamebeast](https://gamebeast.gg/) Roblox SDK

Add analytics, experiments, and remote config to your Roblox experience in one step.

Add it with [Wally](https://wally.run/package/gamebeast-gg/gamebeast), under `[dependencies]` in `wally.toml`:

```toml
gamebeast = "gamebeast-gg/gamebeast@1.0.0"
```

Or install the [Gamebeast Studio plugin](https://create.roblox.com/store/asset/15951241108) from the Creator Store, open **Manage**, and press **SDK**.

Docs: https://docs.gamebeast.gg/sdk/roblox. AI agents can set it up for you through the [Gamebeast MCP server](https://docs.gamebeast.gg/docs/mcp).

## Features
Some of the key features Gamebeast provides include:
- **Remote Configurations**: Easily manage and update configurations in real-time without needing to push new game versions.
- **Engagement Markers**: Track player interactions and events to understand how players are engaging with your experience.
- **User Management**: Simplified user management to easily track and manage players in your experience.
- **Experiments**: Run A/B tests to optimize your experience based on player behavior.
- **Funnels**: Visualize player flow through your experience to identify drop-off points and optimize player retention.
- **Heatmaps**: Visualize player interactions and engagement hotspots in your experience.


## Configurations & Experiments (SDK v2)
Configurations are fetched in bulk on startup and kept fresh by polling for changes. Every config path begins with the configuration's alias or name:

```lua
local Configs = Gamebeast:GetService("Configs")
local spawnRate = Configs:Get({"MyConfig", "spawn", "rate"})
```

Experiments are applied on top of their base configuration as changesets, evaluated per server and per player. Assignments can be read through the Experiments service (`GetAssignmentsForPlayer`, `GetServerAssignments`).

### Targeting properties
Experiments can target players or servers on properties you define. Set them through the Experiments service and they are sent as `context.properties` with assignment requests. The SDK gathers standard Roblox properties (device, input type, country, language, place) on its own.

```lua
local Experiments = Gamebeast:GetService("Experiments")

-- Per player (merged per key; pass nil to a single-property setter to clear it)
Experiments:SetPlayerProperties(player, { vip = true, level = 12, tags = { "beta", "founder" } })
Experiments:SetPlayerProperty(player, "level", 13)

-- Per server (also sent as shared context for player assignments; a player's own value wins)
Experiments:SetServerProperties({ region = "eu", mode = "ranked" })
```

Values must be strings, numbers, booleans, or lists of one of those types (up to 100 items). A player or the server can have up to 100 properties, with names up to 128 characters; the SDK warns and ignores anything outside these limits, which Gamebeast would otherwise reject for the whole server. Set player properties as soon as their data loads: assignment is requested shortly after join, and changing a property afterwards re-resolves that player's assignments.

Relevant `sdkSettings`:
- `markerFlushRate`: seconds between engagement marker batch flushes (default 10, minimum 1).
- `statusPollRate`: seconds between change-detection polls (default 30, minimum 5). During an incident Gamebeast can ask servers to poll less often, never more.
- `assignmentRefreshRate`: seconds between re-requesting experiment assignments for all players and the server (default 30, minimum 10). This is how a dashboard change like a manual group reassignment reaches players already in game.
- `serverReportRate`: seconds between server state reports with player counts and performance (default 30, minimum 10, maximum 45). Player counts are built per minute, so a report has to land every minute.

In Studio, any rate you leave out of `sdkSettings` defaults faster, so dashboard edits show up quickly while you test: `markerFlushRate` 2s, `statusPollRate` 5s, `assignmentRefreshRate` 10s and `serverReportRate` 10s. Rates you set yourself are used as given, in Studio and in live servers.

## Environments
By default the SDK sends to `studio` (development) in Studio and to `production` in live servers. Set `environment` in `sdkSettings` to pick one yourself: `"production"`, `"studio"`, or the key of a custom environment from the dashboard (*Project settings → Environments*), such as `"staging"`. Configurations, experiments, markers, cohorts and server reports all go to it. If the project has no environment with that key, or the SDK key isn't granted it, Gamebeast refuses the SDK's requests, so check the key in the dashboard.

```lua
Gamebeast:Setup({ key = SDK_KEY, sdkSettings = { environment = "staging" } })
```

## When a marker batch fails
When Gamebeast is overloaded it can turn a batch away before storing any of it, and says so. The SDK resends those batches itself, up to 3 times, waiting at least as long as Gamebeast asks and then backing off. At most 5 batches wait at once, and at shutdown they go out with the final flush.

A batch that never left the server (for example, the connection to Gamebeast failed) is sent once more straight away. Any other failure, a timeout included, may have stored part of the batch, and Gamebeast doesn't de-duplicate markers, so the SDK never resends it. Those markers, and batches that are still turned away after 3 resends, go to `Markers:OnMarkersFailed`. You decide whether to send them again with `Markers:RetryFailedMarkersAsync`.

## Chat capture
The SDK records each player chat message as a `Chat` marker, passed through Roblox text filtering first, for Community Pulse sentiment. Two switches turn it off, and capture runs only while both allow it:

- **Dashboard:** *Project Environment Settings → Capture Player Chat*, per environment. Servers pick it up on their next status poll, with no republish. Use it if Roblox has put a [temporary text limit](https://create.roblox.com/docs/ui/temporary-limits) on your game.
- **Code:** the `chatCaptureEnabled` setting (default `true`), in `sdkSettings` or at runtime:

```lua
Gamebeast:UpdateSettings({ chatCaptureEnabled = false })
```

While capture is off, chat messages are neither filtered nor sent.

## Overwolf rewards
Overwolf launchers open your experience with launch data carrying the day the launch earns: a daily **streak** day (only on your streak experience's own links, while its campaign runs) and/or a **season pass** day (on every launcher link while a season is live). The SDK looks each day up in a Gamebeast config, so your team defines what each day grants and can change it from the dashboard without a release.

Create a config with the alias `Overwolf`, keyed by day. What goes inside each day is up to you:

```json
{
  "streak": {
    "1": { "coins": 100 },
    "3": { "coins": 200, "items": ["SpeedBoost"] },
    "7": { "coins": 1000, "items": ["VesperiaHair"] }
  },
  "seasonPass": {
    "1": { "coins": 50 },
    "5": { "items": ["PassTrail"] },
    "14": { "items": ["PassPet"], "badgeId": 2124567890 }
  }
}
```

Then add a server script with your reward function. By the time it runs, the SDK has matched the launch to that day's config entry and checked it hasn't been granted already:

```lua
local Overwolf = Gamebeast:GetService("Overwolf")

--[[
	reward.kind    "streak" or "seasonPass"
	reward.day     the day the launch earned, e.g. 3
	reward.config  your entry for that day, e.g. { coins = 200, items = { "SpeedBoost" } }

	Return false (or error) if the reward couldn't be granted, e.g. their data hasn't loaded,
	and it's offered again on their next launch.
]]
local function onOverwolfReward(player: Player, reward)
	-- TODO: grant reward.config
end

Overwolf:OnReward(onOverwolfReward)
```

`OnReward` runs once per reward a launch earns, including for players already in the server. Days with no entry in the config don't call it. Lookups are per player, so experiments on the config apply.

A streak day only looks up that day's entry. A season pass day is the player's progress across every game in the pass, and a reward unlocked while they played another game is theirs the next time they play yours. So every season pass entry up to that day is offered, lowest first: a player at day 9 who last played your game on day 2 gets your days 3 and 8.

The SDK records what it has granted for each player, in a DataStore (in memory in Studio, so every play session starts fresh). A relaunch the same day is skipped. A lower streak day means the streak reset, and a season pass day below one already granted means a new season began, so those start over. Two servers can't both grant the same day. Anyone can put launch data on a Roblox link, so the SDK can't tell a real day from a made-up one; keep any single day's reward to something you'd be fine giving away.

To keep rewards somewhere else, point each kind at a different path, and the day is added to the end of it:

```lua
Overwolf:SetRewardConfigPaths({
	streak = { "Events", "dailyStreak" },  -- streak day 3 is read from Events.dailyStreak.3
	seasonPass = "SeasonPassRewards",      -- season pass day 3 is read from SeasonPassRewards.3
})
```

For the launch itself, whether or not it earns a reward, use `Overwolf:OnLaunchData(callback)` or `Overwolf:GetLaunchDataAsync(player)`. They give `{ source = "overwolf", streak?, seasonPass?, raw }`, where `raw` is the launch data exactly as the launcher sent it.

Studio never has launch data. To test, simulate a launch: `Overwolf:SimulateLaunchData(player, { streak = 3, seasonPass = 5 })` fires your callbacks as if the player had come from the launcher.

## Changing settings at runtime
The `sdkSettings` passed to `Setup` can be changed on a running SDK with `UpdateSettings`. Settings left out of the table keep their current value, and nothing is applied unless every setting given is valid:

```lua
Gamebeast:UpdateSettings({ statusPollRate = 120, sdkDebugEnabled = true })
```

Changes apply within a few seconds. `environment` and `customUrl` can only be set in `Setup`, since they decide which backend the SDK talks to.

## Installation
To get started with Gamebeast, sign up at https://dashboard.gamebeast.gg/

Gamebeast can be installed directly to Roblox Studio through our Roblox Plugin, or via Roblox focused package managers such as Wally. 

Please visit https://docs.gamebeast.gg/Roblox/Installation for more details.

## Running the tests
Tests live in `tests/` and run under [TestEZ](https://github.com/Roblox/testez) inside Studio. TestEZ is a dev dependency managed by [Forest](https://forest.dev/), mounted at `tests/DevPackages`, so install it once with `forest install` and sync the place with Rojo (`rojo serve`, using the default project). Then press play, switch to the server context, and set the `RunServerTest` or `RunClientTest` attribute on `TestRunnerRemote` in ReplicatedStorage to run them.
