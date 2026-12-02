--[[
    Unit tests for reading Overwolf launcher launch data. Launchers send
    `{ source = "o", st = <day>?, sp = <day>?, MUIDV2 = <id>? }` (older ones
    `{ source = "overwolf", placeId, streak? }`), and anyone can put launch data on a Roblox link, so
    anything else has to be ignored or dropped. No dashboard interaction required.
]]

return function()
    local Players = game:GetService("Players")
    local Gamebeast = game:GetService("ReplicatedStorage"):WaitForChild("Gamebeast")
    local InternalOverwolf = require(Gamebeast.Infra.Server.Modules.InternalOverwolf)
    local Overwolf = require(Gamebeast.Infra.Server.Public.Overwolf)

    local function normalize(launchData)
        return InternalOverwolf:Normalize(launchData)
    end

    describe("Normalize", function()
        it("should read the streak and season pass days the launcher sends", function()
            local data = normalize({ source = "o", st = 3, sp = 12, MUIDV2 = "abc" })
            expect(data).to.be.ok()
            expect(data.source).to.equal("overwolf")
            expect(data.streak).to.equal(3)
            expect(data.seasonPass).to.equal(12)
            expect(data.raw.MUIDV2).to.equal("abc")
        end)

        it("should read either day on its own", function()
            expect(normalize({ source = "o", sp = 1 }).streak).to.equal(nil)
            expect(normalize({ source = "o", sp = 1 }).seasonPass).to.equal(1)
            expect(normalize({ source = "o", st = 2 }).seasonPass).to.equal(nil)
        end)

        it("should treat a launch with no days as an Overwolf launch", function()
            local data = normalize({ source = "o" })
            expect(data).to.be.ok()
            expect(data.streak).to.equal(nil)
            expect(data.seasonPass).to.equal(nil)
        end)

        it("should read launch data from launchers before the short format", function()
            local data = normalize({ source = "overwolf", placeId = "123", streak = 4 })
            expect(data.streak).to.equal(4)
            expect(data.raw.placeId).to.equal("123")
        end)

        it("should ignore launch data from anything but an Overwolf launcher", function()
            expect(normalize(nil)).to.equal(nil)
            expect(normalize("o")).to.equal(nil)
            expect(normalize({ st = 3, sp = 1 })).to.equal(nil)
            expect(normalize({ source = "web", st = 3 })).to.equal(nil)
            expect(normalize({ _gbDeeplink = { deeplinkId = "abc" } })).to.equal(nil)
        end)

        it("should keep fields from newer launchers in raw", function()
            expect(normalize({ source = "o", pass = { tier = 2 } }).raw.pass.tier).to.equal(2)
        end)

        it("should only keep days that are whole numbers from 1 up", function()
            expect(normalize({ source = "o", st = "4" }).streak).to.equal(4)
            expect(normalize({ source = "o", st = 0 }).streak).to.equal(nil)
            expect(normalize({ source = "o", sp = -2 }).seasonPass).to.equal(nil)
            expect(normalize({ source = "o", sp = 1.5 }).seasonPass).to.equal(nil)
            expect(normalize({ source = "o", st = math.huge }).streak).to.equal(nil)
            expect(normalize({ source = "o", st = 0 / 0 }).streak).to.equal(nil)
            expect(normalize({ source = "o", sp = "lots" }).seasonPass).to.equal(nil)
        end)

        it("should not change the table it was given", function()
            local raw = { source = "o", st = "2" }
            normalize(raw)
            expect(raw.source).to.equal("o")
            expect(raw.st).to.equal("2")
        end)
    end)

    describe("SetRewardConfigPaths", function()
        afterEach(function()
            InternalOverwolf:SetRewardConfigPaths({
                streak = { "Overwolf", "streak" },
                seasonPass = { "Overwolf", "seasonPass" },
            })
        end)

        it("should default to the Overwolf config", function()
            expect(table.concat(InternalOverwolf:GetRewardConfigPath("streak"), ".")).to.equal("Overwolf.streak")
            expect(table.concat(InternalOverwolf:GetRewardConfigPath("seasonPass"), ".")).to.equal("Overwolf.seasonPass")
        end)

        it("should change only the kinds it's given", function()
            Overwolf:SetRewardConfigPaths({ streak = { "Events", "dailyStreak" } })
            expect(table.concat(InternalOverwolf:GetRewardConfigPath("streak"), ".")).to.equal("Events.dailyStreak")
            expect(table.concat(InternalOverwolf:GetRewardConfigPath("seasonPass"), ".")).to.equal("Overwolf.seasonPass")
        end)

        it("should take a bare config name", function()
            Overwolf:SetRewardConfigPaths({ seasonPass = "SeasonPassRewards" })
            expect(table.concat(InternalOverwolf:GetRewardConfigPath("seasonPass"), ".")).to.equal("SeasonPassRewards")
        end)

        it("should reject unknown kinds and bad paths without changing anything", function()
            expect(function()
                Overwolf:SetRewardConfigPaths({ streak = { "Events" }, battlePass = { "X" } })
            end).to.throw()
            expect(function()
                Overwolf:SetRewardConfigPaths({ streak = {} })
            end).to.throw()
            expect(function()
                Overwolf:SetRewardConfigPaths({ streak = { "Events", 3 } })
            end).to.throw()
            expect(table.concat(InternalOverwolf:GetRewardConfigPath("streak"), ".")).to.equal("Overwolf.streak")
        end)
    end)

    describe("OnLaunchData", function()
        it("should require a callback", function()
            expect(function()
                Overwolf:OnLaunchData(nil)
            end).to.throw()
            expect(function()
                Overwolf:OnReward(nil)
            end).to.throw()
        end)

        it("should fire for simulated launches, including ones before it connected", function()
            local player = Players:GetPlayers()[1]
            if not player then
                return -- Needs a player in the Studio test session
            end

            Overwolf:SimulateLaunchData(player, { streak = 2 })

            local received = {}
            local connection = Overwolf:OnLaunchData(function(launchedPlayer, launchData)
                if launchedPlayer == player then
                    table.insert(received, launchData)
                end
            end)

            Overwolf:SimulateLaunchData(player, { st = 3, seasonPass = 7 })
            task.wait()
            connection:Disconnect()

            expect(received[1].streak).to.equal(2)
            expect(received[2].streak).to.equal(3)
            expect(received[2].seasonPass).to.equal(7)
            expect(Overwolf:GetLaunchDataAsync(player).seasonPass).to.equal(7)
        end)

        it("should give each callback its own copy", function()
            local player = Players:GetPlayers()[1]
            if not player then
                return
            end

            Overwolf:SimulateLaunchData(player, { streak = 5 })

            local connection = Overwolf:OnLaunchData(function(_, launchData)
                launchData.streak = 99
            end)
            task.wait()
            connection:Disconnect()

            expect(Overwolf:GetLaunchDataAsync(player).streak).to.equal(5)
        end)
    end)
end
