--[[
    Unit tests for resending marker batches the backend turned away with a retry-safe 503
    (`gamebeast-retry-safe: true`). The network is stubbed, so nothing is sent.
]]

return function()
    local Modules = game:GetService("ReplicatedStorage"):WaitForChild("Gamebeast").Infra.Server.Modules
    local SafeRetry = require(Modules.SafeRetry)
    local GBRequests = require(Modules.GBRequests)
    local EngagementMarkers = require(Modules.EngagementMarkers)

    local SAFE_HEADERS = { ["gamebeast-retry-safe"] = "true", ["retry-after"] = "17" }
    local SHED = { message = "Service temporarily unavailable" }

    local function low()
        return 0
    end

    local function high()
        return 1
    end

    describe("SafeRetry", function()
        it("should only treat a 503 with the retry-safe header as safe to resend", function()
            expect(SafeRetry:IsRetrySafe(503, SAFE_HEADERS)).to.equal(true)
            expect(SafeRetry:IsRetrySafe(503, { ["Gamebeast-Retry-Safe"] = "true" })).to.equal(true)
            expect(SafeRetry:IsRetrySafe(503, { ["retry-after"] = "10" })).to.equal(false)
            expect(SafeRetry:IsRetrySafe(500, SAFE_HEADERS)).to.equal(false)
            expect(SafeRetry:IsRetrySafe(503, nil)).to.equal(false)
        end)

        it("should never resend before retry-after, then back off up to 120s", function()
            expect(SafeRetry:GetDelay(SAFE_HEADERS, 1, low)).to.equal(17)
            expect(SafeRetry:GetDelay(SAFE_HEADERS, 1, high)).to.equal(34)
            expect(SafeRetry:GetDelay(SAFE_HEADERS, 3, high)).to.equal(120)
        end)

        it("should wait 10s when retry-after is missing or not a number of seconds", function()
            expect(SafeRetry:GetDelay({}, 1, low)).to.equal(10)
            expect(SafeRetry:GetDelay({ ["retry-after"] = "Wed, 21 Oct 2026 07:28:00 GMT" }, 1, low)).to.equal(10)
        end)

        it("should only treat errors from before the request was sent as never sent", function()
            expect(SafeRetry:WasNeverSent("HttpError: DnsResolve")).to.equal(true)
            expect(SafeRetry:WasNeverSent("HttpError: ConnectFail")).to.equal(true)
            expect(SafeRetry:WasNeverSent("HttpError: SslConnectFail")).to.equal(true)
            expect(SafeRetry:WasNeverSent("Number of requests exceeded limit")).to.equal(true)
            expect(SafeRetry:WasNeverSent("HttpError: Timedout")).to.equal(false)
            expect(SafeRetry:WasNeverSent("HttpError: NetFail")).to.equal(false)
            expect(SafeRetry:WasNeverSent(nil)).to.equal(false)
        end)
    end)

    describe("EngagementMarkers resends", function()
        local originalRequest
        local calls
        local failed
        local failedConnection

        local function hasType(markers, markerType)
            for _, marker in markers do
                if marker.type == markerType then
                    return true
                end
            end
            return false
        end

        -- The SDK's own flush loop runs too, so only count the batches carrying this test's marker
        local function callsWith(markerType)
            local found = {}
            for _, markers in calls do
                if hasType(markers, markerType) then
                    table.insert(found, markers)
                end
            end
            return found
        end

        local function waitFor(condition, timeout)
            local start = tick()
            while not condition() and tick() - start < timeout do
                task.wait(0.1)
            end
        end

        local function respondWith(respond)
            GBRequests.GBRequestAsync = function(_, _, data)
                table.insert(calls, data.markers)
                return respond(data.markers)
            end
        end

        beforeEach(function()
            originalRequest = GBRequests.GBRequestAsync
            calls = {}
            failed = {}
            failedConnection = EngagementMarkers.MarkersFailed:Connect(function(markers)
                table.insert(failed, markers)
            end)
        end)

        afterEach(function()
            GBRequests.GBRequestAsync = originalRequest
            failedConnection:Disconnect()
        end)

        it("should resend the same batch after a retry-safe 503", function()
            local shed = true
            respondWith(function(markers)
                if shed and hasType(markers, "SafeRetryResent") then
                    shed = false
                    return false, SHED, 503, { ["gamebeast-retry-safe"] = "true", ["retry-after"] = "1" }
                end
                return true, {}, 200, {}
            end)

            EngagementMarkers:SDKMarker("SafeRetryResent", 1)
            EngagementMarkers:SendMarkers()
            waitFor(function()
                return #callsWith("SafeRetryResent") >= 2
            end, 10)

            local sent = callsWith("SafeRetryResent")
            expect(#sent).to.equal(2)
            expect(sent[2]).to.equal(sent[1])
        end)

        it("should hand a 503 without the header to MarkersFailed instead of resending it", function()
            respondWith(function()
                return false, { message = "upstream connect error" }, 503, { ["retry-after"] = "1" }
            end)

            EngagementMarkers:SDKMarker("SafeRetryPlain", 1)
            EngagementMarkers:SendMarkers()
            waitFor(function()
                return #callsWith("SafeRetryPlain") >= 1
            end, 10)
            task.wait(2.5)

            expect(#callsWith("SafeRetryPlain")).to.equal(1)
            local handedOver = false
            for _, markers in failed do
                handedOver = handedOver or hasType(markers, "SafeRetryPlain")
            end
            expect(handedOver).to.equal(true)
        end)

        -- RetryFailedMarkersAsync: the developer is already retrying, so a resend would send them twice
        it("should not resend a batch the developer sent", function()
            respondWith(function()
                return false, SHED, 503, { ["gamebeast-retry-safe"] = "true", ["retry-after"] = "1" }
            end)

            local sent = EngagementMarkers:SendMarkers({ { type = "SafeRetryCustom", markerId = "custom" } })
            task.wait(2.5)

            expect(sent).to.equal(false)
            expect(#callsWith("SafeRetryCustom")).to.equal(1)
        end)
    end)
end
