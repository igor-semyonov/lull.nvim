-- Write actions against the Slack Web API. Each takes a group (for its
-- workspace descriptor + channel/thread ids) and, where relevant, a specific
-- message. Callbacks are cb(ok, err); missing scopes surface as err strings.
--
-- Required extra scopes beyond read: chat:write, reactions:write.

local client = require("lull.client")

local M = {}

-- Mark a conversation (or thread) read up to its latest message.
function M.mark_read(group, cb)
  local latest = group.messages[#group.messages]
  if not latest then
    cb(true, nil)
    return
  end
  client.call(group.ws, "conversations.mark",
    { channel = group.channel_id, ts = latest.ts_raw },
    function(_, err)
      cb(err == nil, err)
    end)
end

-- Add or remove a reaction on a specific message.
function M.react(group, message, emoji, add, cb)
  local method = add and "reactions.add" or "reactions.remove"
  client.call(group.ws, method,
    { channel = group.channel_id, timestamp = message.ts_raw, name = emoji },
    function(_, err)
      cb(err == nil, err)
    end)
end

-- Post a message. For threads (or when replying to a message that owns a
-- thread), pass thread_ts so it lands in-thread rather than in the channel.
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

-- Edit one of your own messages.
function M.edit(group, message, new_text, cb)
  client.call(group.ws, "chat.update",
    { channel = group.channel_id, ts = message.ts_raw, text = new_text },
    function(_, err)
      cb(err == nil, err)
    end)
end

-- Delete one of your own messages.
function M.delete(group, message, cb)
  client.call(group.ws, "chat.delete",
    { channel = group.channel_id, ts = message.ts_raw },
    function(_, err)
      cb(err == nil, err)
    end)
end

-- Resolve a permalink for "open in Slack" (the escape hatch). Falls back to a
-- constructed archive URL if the API call is unavailable.
function M.permalink(group, message, cb)
  local ts = message and message.ts_raw or (group.messages[#group.messages] and group.messages[#group.messages].ts_raw)
  if not ts then
    -- No message; open the conversation root from the archive base.
    cb((group.archive or "") .. "archives/" .. group.channel_id)
    return
  end
  client.call(group.ws, "chat.getPermalink",
    { channel = group.channel_id, message_ts = ts },
    function(json, err)
      if not err and json and json.permalink then
        cb(json.permalink)
        return
      end
      -- Construct: <archive>archives/<channel>/p<ts-without-dot>[?thread_ts=]
      local p = "p" .. ts:gsub("%.", "")
      local url = (group.archive or "") .. "archives/" .. group.channel_id .. "/" .. p
      if group.thread_ts then
        url = url .. "?thread_ts=" .. group.thread_ts .. "&cid=" .. group.channel_id
      end
      cb(url)
    end)
end

return M
