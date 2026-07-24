-- Slack provider: fetches conversations across ALL configured workspaces in
-- parallel and merges them into one activity-sorted list.
--
-- Auth: a user token (xoxp-…) per workspace. Recommended scopes:
--   read:     channels:read groups:read im:read mpim:read users:read
--             channels:history groups:history im:history mpim:history
--   write:    chat:write reactions:write  (for reply/react/mark from lull)
-- Missing scopes surface as inline errors, they don't crash the UI.
--
-- Thread model: Slack has no "threads I follow" endpoint. lull always fetches
-- replies for threads you've pinned locally, and — when scan_threads is on —
-- additionally derives active threads from your channels (messages with
-- reply_count > 0).
--
-- Group shape (consumed by ui.lua + actions.lua):
--   id         stable lull id: channel id, or "<channel>:<thread_ts>" for threads
--   kind       "dm" | "mpim" | "channel" | "thread"
--   title      human label
--   unread     integer approximate unread count
--   workspace  workspace label (for display + disambiguation)
--   ws         workspace descriptor (name/token/gov/api_base) — in-memory only
--   team_id    Slack team id (for local state keying + deep links)
--   archive    archive base url from auth.test (for "open in Slack")
--   channel_id Slack conversation id
--   thread_ts  parent ts when kind == "thread", else nil
--   last_ts    unix seconds of most recent message (for sorting)
--   messages   list of { author, user_id, ts, ts_raw, text, reactions }

local config = require("lull.config")
local client = require("lull.client")
local store = require("lull.store")

local M = {}

-- Per-workspace user-name cache: cache[team_id][user_id] = display name.
local name_cache = {}

local function resolve_name(ws, team_id, id, self_id, cb)
  if not id then
    cb("unknown")
    return
  end
  if id == self_id then
    cb("you")
    return
  end
  name_cache[team_id] = name_cache[team_id] or {}
  if name_cache[team_id][id] then
    cb(name_cache[team_id][id])
    return
  end
  client.call(ws, "users.info", { user = id }, function(json, err)
    local prof = json and json.user and json.user.profile
    local name = (not err and json and json.user
        and ((prof and prof.display_name ~= "" and prof.display_name)
          or json.user.real_name or json.user.name))
      or id
    name_cache[team_id][id] = name
    cb(name)
  end)
end

-- Convert one raw Slack message into lull's message shape.
local function build_message(ws, team_id, m, self_id, cb)
  local ts = tonumber(m.ts) or 0
  local reactions = {}
  for _, r in ipairs(m.reactions or {}) do
    reactions[#reactions + 1] = { name = r.name, count = r.count }
  end
  resolve_name(ws, team_id, m.user or m.bot_id, self_id, function(name)
    cb({
      author = name,
      user_id = m.user,
      ts = math.floor(ts),
      ts_raw = m.ts, -- exact string ts, needed for react/edit/delete
      text = m.text or "",
      reactions = reactions,
      reply_count = tonumber(m.reply_count) or 0, -- >0 marks a thread parent
    })
  end)
end

-- Newest-first Slack history -> chronological message list + unread count.
local function assemble(ws, team_id, msgs, last_read, self_id, cb)
  local ordered = {}
  for i = #msgs, 1, -1 do
    ordered[#ordered + 1] = msgs[i]
  end
  local unread = 0
  for _, m in ipairs(ordered) do
    local ts = tonumber(m.ts) or 0
    if ts > last_read and m.user ~= self_id then
      unread = unread + 1
    end
  end
  client.map_async(ordered, function(m, done)
    build_message(ws, team_id, m, self_id, done)
  end, function(built)
    cb(built, unread)
  end)
end

-- Build a normal conversation group (dm/mpim/channel) from a channel object.
local function build_conversation(ws, team_id, archive, chan, self_id, cb)
  client.call(ws, "conversations.history",
    { channel = chan.id, limit = config.options.per_conversation },
    function(json, err)
      if err then
        cb(nil)
        return
      end
      local last_read = tonumber(chan.last_read or "0") or 0
      assemble(ws, team_id, json.messages or {}, last_read, self_id, function(built, unread)
        local kind = chan.is_im and "dm" or (chan.is_mpim and "mpim" or "channel")
        local title = chan.user_name
          or (chan.name and ("#" .. chan.name))
          or chan.name_normalized
          or "conversation"
        local last_ts = built[#built] and built[#built].ts or 0
        cb({
          id = chan.id,
          kind = kind,
          title = title,
          unread = unread,
          workspace = ws.name,
          ws = ws,
          team_id = team_id,
          archive = archive,
          channel_id = chan.id,
          last_ts = last_ts,
          messages = built,
        })
      end)
    end)
end

-- Build a thread group from a channel id + parent thread_ts.
local function build_thread(ws, team_id, archive, channel_id, thread_ts, chan_label, self_id, cb)
  client.call(ws, "conversations.replies",
    { channel = channel_id, ts = thread_ts, limit = config.options.per_conversation },
    function(json, err)
      if err then
        cb(nil)
        return
      end
      -- replies come oldest-first already; reuse assemble by passing as-is
      -- reversed so assemble's reverse yields chronological order.
      local msgs = json.messages or {}
      local reversed = {}
      for i = #msgs, 1, -1 do
        reversed[#reversed + 1] = msgs[i]
      end
      assemble(ws, team_id, reversed, 0, self_id, function(built, unread)
        local root = built[1]
        local snippet = root and root.text:gsub("\n", " "):sub(1, 40) or thread_ts
        local last_ts = built[#built] and built[#built].ts or 0
        cb({
          id = channel_id .. ":" .. thread_ts,
          kind = "thread",
          title = (chan_label or "#thread") .. " · " .. snippet,
          unread = unread,
          workspace = ws.name,
          ws = ws,
          team_id = team_id,
          archive = archive,
          channel_id = channel_id,
          thread_ts = thread_ts,
          last_ts = last_ts,
          messages = built,
        })
      end)
    end)
end

-- Fetch every group for a single workspace; cb(groups_list) (never errors out
-- the whole run — a failed workspace yields {} plus a logged note in err_out).
local function fetch_workspace(ws, err_out, cb)
  client.call(ws, "auth.test", {}, function(auth, err)
    if err then
      err_out[#err_out + 1] = ws.name .. ": " .. err
      cb({})
      return
    end
    local self_id = auth.user_id
    local team_id = auth.team_id
    local archive = auth.url -- e.g. https://team.slack.com/  (or gov domain)

    client.call(ws, "users.conversations", {
      types = "public_channel,private_channel,im,mpim",
      limit = config.options.max_conversations,
      exclude_archived = true,
    }, function(json, cerr)
      if cerr then
        err_out[#err_out + 1] = ws.name .. ": " .. cerr
        cb({})
        return
      end
      local channels = json.channels or {}

      -- Resolve DM counterpart names, and drop locally-hidden conversations
      -- BEFORE spending history calls on them.
      local visible = {}
      client.map_async(channels, function(chan, done)
        if store.is_hidden(team_id, chan.id) and not store.is_pinned(team_id, chan.id) then
          done(nil)
        elseif chan.is_im and chan.user then
          resolve_name(ws, team_id, chan.user, self_id, function(name)
            chan.user_name = name
            done(chan)
          end)
        else
          done(chan)
        end
      end, function(resolved)
        for _, c in ipairs(resolved) do
          if c then
            visible[#visible + 1] = c
          end
        end

        -- Build normal conversation groups.
        client.map_async(visible, function(chan, done)
          build_conversation(ws, team_id, archive, chan, self_id, done)
        end, function(conv_groups)
          local groups = {}
          for _, g in ipairs(conv_groups) do
            if g then
              groups[#groups + 1] = g
            end
          end

          -- Derive thread targets: always pinned threads for this team, plus
          -- (when scanning) any channel messages we saw with replies.
          local thread_targets = {} -- { channel_id, thread_ts, label }
          local seen = {}
          local function add_target(cid, tts, label)
            local key = cid .. ":" .. tts
            if not seen[key] then
              seen[key] = true
              thread_targets[#thread_targets + 1] =
                { channel_id = cid, thread_ts = tts, label = label }
            end
          end

          -- Always include threads pinned locally (pin id "<channel>:<ts>").
          for _, id in ipairs(store.pinned_thread_ids(team_id)) do
            local cid, tts = id:match("^(.-):(.+)$")
            if cid and tts then
              add_target(cid, tts, "#thread")
            end
          end

          -- When scanning, derive active threads from channel messages that
          -- have replies (reply_count > 0).
          if config.options.scan_threads then
            local allow = config.options.scan_channels
            for _, g in ipairs(groups) do
              if g.kind == "channel" then
                local ok = true
                if allow then
                  ok = vim.tbl_contains(allow, g.channel_id)
                    or vim.tbl_contains(allow, g.title:gsub("^#", ""))
                end
                if ok then
                  for _, m in ipairs(g.messages) do
                    if m.reply_count and m.reply_count > 0 then
                      add_target(g.channel_id, m.ts_raw, g.title)
                    end
                  end
                end
              end
            end
          end

          client.map_async(thread_targets, function(t, done)
            build_thread(ws, team_id, archive, t.channel_id, t.thread_ts, t.label, self_id, done)
          end, function(thread_groups)
            for _, g in ipairs(thread_groups) do
              if g then
                groups[#groups + 1] = g
              end
            end
            cb(groups)
          end)
        end)
      end)
    end)
  end)
end

---@param cb fun(groups: table[], err: string?)
function M.fetch(cb)
  local workspaces = config.resolve_workspaces()
  if #workspaces == 0 then
    cb(nil, "no Slack tokens; add one to " .. config.options.token_dir:format("~/.config"))
    return
  end

  local err_out = {}
  client.map_async(workspaces, function(ws, done)
    fetch_workspace(ws, err_out, done)
  end, function(per_ws)
    local out = {}
    for _, groups in ipairs(per_ws) do
      for _, g in ipairs(groups or {}) do
        if not config.options.unread_only or g.unread > 0 then
          out[#out + 1] = g
        end
      end
    end
    -- Most recent activity first (favorites/pins reordering happens in the UI).
    table.sort(out, function(a, b)
      return (a.last_ts or 0) > (b.last_ts or 0)
    end)

    local err = nil
    if #out == 0 and #err_out > 0 then
      err = table.concat(err_out, " | ")
    end
    cb(out, err)
  end)
end

return M
