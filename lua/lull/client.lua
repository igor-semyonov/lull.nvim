-- Slack Web API transport over async `curl` (no Node dependency). Each call is
-- scoped to a workspace descriptor so GovSlack and normal workspaces coexist.

local config = require("lull.config")

local M = {}

-- Absolute path to curl, substituted at build time by the Nix derivation.
-- Falls back to a PATH lookup when unsubstituted (e.g. running from source).
local curl = "@curl@"
if curl == "@" .. "curl@" then
	curl = "curl"
end

-- Form-encoded POST to a Slack method. cb(json, err); err never leaks the token.
function M.call(ws, method, params, cb)
	local args = {
		curl,
		"-sS",
		"-X",
		"POST",
		config.api_base(ws) .. method,
		"-H",
		"Authorization: Bearer " .. ws.token,
		"-H",
		"Content-Type: application/x-www-form-urlencoded; charset=utf-8",
	}
	for k, v in pairs(params or {}) do
		args[#args + 1] = "--data-urlencode"
		args[#args + 1] = string.format("%s=%s", k, tostring(v))
	end
	vim.system(args, { text = true }, function(res)
		if res.code ~= 0 then
			cb(nil, ("curl failed (%d): %s"):format(res.code, res.stderr or ""))
			return
		end
		local ok, json = pcall(vim.json.decode, res.stdout or "")
		if not ok then
			cb(nil, "invalid JSON from Slack: " .. tostring(res.stdout))
			return
		end
		if not json.ok then
			-- Missing scopes are the common setup snag; name them.
			local err = tostring(json.error)
			if json.needed then
				err = err .. " (needs scope: " .. tostring(json.needed) .. ")"
			end
			cb(nil, "slack: " .. err)
			return
		end
		cb(json, nil)
	end)
end

-- Async barrier: run fn per item, collect results, then done(list).
function M.map_async(items, fn, done)
	local n = #items
	if n == 0 then
		done({})
		return
	end
	local results, remaining = {}, n
	for i, item in ipairs(items) do
		fn(item, function(value)
			results[i] = value
			remaining = remaining - 1
			if remaining == 0 then
				done(results)
			end
		end)
	end
end

return M
