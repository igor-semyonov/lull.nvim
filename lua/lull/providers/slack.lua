-- Slack provider: talks to the Slack Web API over `curl` (async, via
-- vim.system) so there is no Node/npm dependency.
--
-- Auth: expects an official user token (xoxp-...) with at least these scopes:
--   im:read, im:history, mpim:read, mpim:history, users:read
-- For threads you additionally want: channels:history, groups:history and
-- channels:read (to see replies in channels you're a member of).
--
-- The unread model over the official API is limited: we approximate "unread"
-- as messages newer than the conversation's `last_read` cursor when Slack
-- returns one, otherwise 0. This is documented so it isn't mistaken for a bug.

local config = require("lull.config")

local M = {}

local API = "https://slack.com/api/"

-- Async POST to a Slack method. Body is form-encoded. Calls cb(json, err).
local function api(method, params, token, cb)
  local args = { "curl", "-sS", "-X", "POST", API .. method,
    "-H", "Authorization: Bearer " .. token,
    "-H", "Content-Type: application/x-www-form-urlencoded; charset=utf-8" }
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
      cb(nil, "slack error: " .. tostring(json.error))
      return
    end
    cb(json, nil)
  end)
end

-- Minimal async barrier: run `fn` for each item, collect results, then done().
local function map_async(items, fn, done)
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

-- Resolve a display name for a user id, with a tiny cache.
local name_cache = {}
local function resolve_name(id, token, cb)
  if not id then
    cb("unknown")
    return
  end
  if name_cache[id] then
    cb(name_cache[id])
    return
  end
  api("users.info", { user = id }, token, function(json, err)
    local name = (not err and json and json.user
      and (json.user.profile and json.user.profile.display_name ~= "" and json.user.profile.display_name
        or json.user.real_name or json.user.name)) or id
    name_cache[id] = name
    cb(name)
  end)
end

-- Build one conversation group from an im/mpim channel object.
local function build_dm_group(chan, self_id, token, cb)
  api("conversations.history",
    { channel = chan.id, limit = config.options.per_conversation },
    token,
    function(json, err)
      if err then
        cb(nil)
        return
      end
      local msgs = json.messages or {}
      -- Slack returns newest-first; reverse to chronological.
      local ordered = {}
      for i = #msgs, 1, -1 do
        ordered[#ordered + 1] = msgs[i]
      end
      local last_read = tonumber(chan.last_read or "0") or 0
      local unread = 0
      local out = {}
      map_async(ordered, function(m, done)
        local ts = tonumber(m.ts) or 0
        if ts > last_read and (m.user ~= self_id) then
          unread = unread + 1
        end
        local author = m.user == self_id and "you" or nil
        if author then
          done({ author = "you", ts = math.floor(ts), text = m.text or "" })
        else
          resolve_name(m.user, token, function(name)
            done({ author = name, ts = math.floor(ts), text = m.text or "" })
          end)
        end
      end, function(built)
        for _, b in ipairs(built) do
          out[#out + 1] = b
        end
        local title = chan.user_name or chan.name or "DM"
        cb({ kind = "dm", title = title, unread = unread, messages = out })
      end)
    end)
end

---@param cb fun(groups: table[], err: string?)
function M.fetch(cb)
  local token = config.resolve_token()
  if not token then
    cb(nil, "no Slack token; set $SLACK_TOKEN or the token file")
    return
  end
  api("auth.test", {}, token, function(auth, err)
    if err then
      cb(nil, err)
      return
    end
    local self_id = auth.user_id
    api("users.conversations",
      { types = "im,mpim", limit = 100, exclude_archived = true },
      token,
      function(json, cerr)
        if cerr then
          cb(nil, cerr)
          return
        end
        local channels = json.channels or {}
        -- Resolve counterpart names for 1:1 DMs first, then build groups.
        map_async(channels, function(chan, done)
          if chan.user then
            resolve_name(chan.user, token, function(name)
              chan.user_name = name
              done(chan)
            end)
          else
            done(chan)
          end
        end, function(withnames)
          map_async(withnames, function(chan, done)
            build_dm_group(chan, self_id, token, done)
          end, function(groups)
            local out = {}
            for _, g in ipairs(groups) do
              if g and (not config.options.unread_only or g.unread > 0) then
                out[#out + 1] = g
              end
            end
            -- Unread groups first, then most-recent activity.
            table.sort(out, function(a, b)
              if (a.unread > 0) ~= (b.unread > 0) then
                return a.unread > 0
              end
              local at = a.messages[#a.messages] and a.messages[#a.messages].ts or 0
              local bt = b.messages[#b.messages] and b.messages[#b.messages].ts or 0
              return at > bt
            end)
            cb(out, nil)
          end)
        end)
      end)
  end)
end

return M
