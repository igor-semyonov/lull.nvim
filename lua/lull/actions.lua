-- Slack write actions. cb(ok, err). Needs scopes chat:write, reactions:write.

local client = require("lull.client")

local M = {}

-- Mark a conversation read up to its latest message.
function M.mark_read(group, cb)
	local latest = group.messages[#group.messages]
	if not latest then
		cb(true, nil)
		return
	end
	client.call(group.ws, "conversations.mark", { channel = group.channel_id, ts = latest.ts_raw }, function(_, err)
		cb(err == nil, err)
	end)
end

function M.react(group, message, emoji, add, cb)
	local method = add and "reactions.add" or "reactions.remove"
	client.call(
		group.ws,
		method,
		{ channel = group.channel_id, timestamp = message.ts_raw, name = emoji },
		function(_, err)
			cb(err == nil, err)
		end
	)
end

-- Post a message; pass thread_ts to land it in-thread rather than the channel.
function M.post(group, text, thread_ts, cb)
	local params = { channel = group.channel_id, text = text }
	local tts = thread_ts or group.thread_ts
	if tts then
		params.thread_ts = tts
	end
	client.call(group.ws, "chat.postMessage", params, function(_, err)
		cb(err == nil, err)
	end)
end

function M.edit(group, message, new_text, cb)
	client.call(
		group.ws,
		"chat.update",
		{ channel = group.channel_id, ts = message.ts_raw, text = new_text },
		function(_, err)
			cb(err == nil, err)
		end
	)
end

function M.delete(group, message, cb)
	client.call(group.ws, "chat.delete", { channel = group.channel_id, ts = message.ts_raw }, function(_, err)
		cb(err == nil, err)
	end)
end

-- Permalink for "open in Slack", falling back to a constructed archive URL.
function M.permalink(group, message, cb)
	local ts = message and message.ts_raw
		or (group.messages[#group.messages] and group.messages[#group.messages].ts_raw)
	if not ts then
		cb((group.archive or "") .. "archives/" .. group.channel_id)
		return
	end
	client.call(group.ws, "chat.getPermalink", { channel = group.channel_id, message_ts = ts }, function(json, err)
		if not err and json and json.permalink then
			cb(json.permalink)
			return
		end
		-- <archive>archives/<channel>/p<ts-without-dot>[?thread_ts=]
		local p = "p" .. ts:gsub("%.", "")
		local url = (group.archive or "") .. "archives/" .. group.channel_id .. "/" .. p
		if group.thread_ts then
			url = url .. "?thread_ts=" .. group.thread_ts .. "&cid=" .. group.channel_id
		end
		cb(url)
	end)
end

return M
