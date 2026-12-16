--[[
	The Gamebeast SDK is Copyright © 2023 Gamebeast, Inc. to present.
	All rights reserved.
	
	SafeRetry.luau
	
	Description:
		Whether a failed request can be resent without duplicating data, and how long to wait first.
	
--]]

--= Root =--
local SafeRetry = { }

--= Constants =--

-- Only a 503 with this header was answered without reaching anything that stores data, so of the
-- responses only it can be resent. Any other failure may have been partly stored, and the backend
-- doesn't de-duplicate markers. SDK_RETRY_SAFE_HEADER in the backend's @gamebeast/sdk-contract.
local RETRY_SAFE_HEADER = "gamebeast-retry-safe"
local DEFAULT_RETRY_AFTER = 10
local MAX_RETRY_DELAY = 120
-- RequestAsync errors raised before the request was sent, so resending can't duplicate it. Any other
-- error (Timedout, NetFail, Aborted, ...) can come after the backend received and stored it.
local NEVER_SENT_ERRORS = {
	"dnsresolve",
	"connectfail", -- SslConnectFail too
	"number of requests exceeded", -- HttpService's own request budget
}

--= Internal Functions =--

-- Header names may come back in any case
local function GetHeader(headers : {[string] : string}?, name : string) : string?
	if not headers then
		return nil
	end

	for key, value in headers do
		if string.lower(key) == name then
			return value
		end
	end

	return nil
end

--= API Functions =--

function SafeRetry:IsRetrySafe(statusCode : number?, headers : {[string] : string}?) : boolean
	return statusCode == 503 and GetHeader(headers, RETRY_SAFE_HEADER) == "true"
end

-- Whether an error thrown by RequestAsync came before the request was sent
function SafeRetry:WasNeverSent(requestError : any) : boolean
	local message = string.lower(tostring(requestError))
	for _, pattern in NEVER_SENT_ERRORS do
		if string.find(message, pattern, 1, true) then
			return true
		end
	end

	return false
end

-- Seconds before resend number `attempt` (1 for the first). Never sooner than the server's
-- retry-after, then exponential backoff with full jitter on top, so servers that were turned away
-- together don't all come back together.
function SafeRetry:GetDelay(headers : {[string] : string}?, attempt : number, random : (() -> number)?) : number
	local retryAfter = tonumber(GetHeader(headers, "retry-after")) or DEFAULT_RETRY_AFTER
	retryAfter = math.clamp(retryAfter, 1, MAX_RETRY_DELAY)

	local ceiling = math.min(MAX_RETRY_DELAY, retryAfter * 2 ^ attempt)
	return retryAfter + (random or math.random)() * (ceiling - retryAfter)
end

--= Return Module =--
return SafeRetry
