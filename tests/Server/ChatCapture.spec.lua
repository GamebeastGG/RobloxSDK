--[[
    Unit tests for whether player chat is captured: the chatCaptureEnabled setting and the dashboard's
    per-environment switch, sent as `chatCaptureEnabled` in the bootstrap and status payloads. No
    dashboard interaction required.
]]

return function()
    local DataCache = require(game:GetService("ReplicatedStorage"):WaitForChild("Gamebeast").Infra.Shared.Modules.DataCache)
    local Updater = require(game:GetService("ReplicatedStorage"):WaitForChild("Gamebeast").Infra.Server.Modules.Updater)

    local settings = DataCache:Get("Settings")

    describe("IsChatCaptureEnabled", function()
        local previousSetting

        beforeAll(function()
            previousSetting = settings.chatCaptureEnabled
        end)

        beforeEach(function()
            settings.chatCaptureEnabled = true
            Updater:SetChatCaptureDirective(nil)
        end)

        afterAll(function()
            settings.chatCaptureEnabled = previousSetting
            -- No getter for the live switch, so the SDK runs with capture on until the next status poll
            Updater:SetChatCaptureDirective(nil)
        end)

        it("should capture by default", function()
            expect(Updater:IsChatCaptureEnabled()).to.equal(true)
        end)

        it("should stop when the dashboard turns it off and resume when it turns it back on", function()
            Updater:SetChatCaptureDirective(false)
            expect(Updater:IsChatCaptureEnabled()).to.equal(false)

            Updater:SetChatCaptureDirective(true)
            expect(Updater:IsChatCaptureEnabled()).to.equal(true)
        end)

        -- Only Roblox projects get the field, and backends from before it never send it
        it("should capture when the payload carries no switch", function()
            Updater:SetChatCaptureDirective(false)
            Updater:SetChatCaptureDirective(nil)
            expect(Updater:IsChatCaptureEnabled()).to.equal(true)
        end)

        it("should treat a malformed switch as absent", function()
            Updater:SetChatCaptureDirective(false)
            Updater:SetChatCaptureDirective("false" :: any)
            expect(Updater:IsChatCaptureEnabled()).to.equal(true)

            Updater:SetChatCaptureDirective(0 :: any)
            expect(Updater:IsChatCaptureEnabled()).to.equal(true)
        end)

        it("should stop when the setting is off, whatever the dashboard says", function()
            settings.chatCaptureEnabled = false
            Updater:SetChatCaptureDirective(true)
            expect(Updater:IsChatCaptureEnabled()).to.equal(false)
        end)

        it("should need both the setting and the dashboard to capture", function()
            settings.chatCaptureEnabled = true
            Updater:SetChatCaptureDirective(false)
            expect(Updater:IsChatCaptureEnabled()).to.equal(false)

            settings.chatCaptureEnabled = false
            Updater:SetChatCaptureDirective(false)
            expect(Updater:IsChatCaptureEnabled()).to.equal(false)
        end)
    end)
end
