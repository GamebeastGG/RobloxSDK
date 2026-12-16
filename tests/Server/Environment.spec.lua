--[[
    Unit tests for the environment setting. Setup validates every setting before it starts anything,
    so a refused value throws without touching the running SDK. An accepted one is put back.
]]

return function()
    local GamebeastModule = game:GetService("ReplicatedStorage"):WaitForChild("Gamebeast")
    local Gamebeast = require(GamebeastModule)
    local DataCache = require(GamebeastModule.Infra.Shared.Modules.DataCache)

    local function setupWith(environment)
        local sdkSettings = table.clone(DataCache:Get("Settings"))
        sdkSettings.environment = environment
        Gamebeast:Setup({ key = DataCache:Get("Key"), sdkSettings = sdkSettings })
    end

    describe("environment setting", function()
        local previous

        beforeEach(function()
            previous = DataCache:Get("Settings")
        end)

        afterEach(function()
            -- Setup keeps the table it is given, so this restores the live one
            Gamebeast:Setup({ key = DataCache:Get("Key"), sdkSettings = previous })
        end)

        it("should accept a custom environment's key", function()
            setupWith("staging")
            expect(DataCache:Get("Settings").environment).to.equal("staging")
        end)

        it("should still accept production and studio", function()
            setupWith("production")
            expect(DataCache:Get("Settings").environment).to.equal("production")

            setupWith("studio")
            expect(DataCache:Get("Settings").environment).to.equal("studio")
        end)

        it("should refuse a blank key or a value that isn't a string", function()
            for _, value in { "", "   ", 3, true } do
                local ok, message = pcall(setupWith, value)
                expect(ok).to.equal(false)
                expect(string.find(tostring(message), "environment", 1, true)).to.be.ok()
            end
            expect(DataCache:Get("Settings")).to.equal(previous)
        end)
    end)
end
