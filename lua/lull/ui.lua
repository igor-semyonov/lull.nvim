-- lull UI: renders conversations into a plain, high-contrast scratch buffer
-- built for heavy zoom + text-to-speech navigation.
--
-- Layout:
--   * Favorite groups first (each named group is its own section).
--   * Then everything else, most-recent activity first.
--   * Locally hidden conversations are omitted (unless pinned).
--   * Pinned conversations are marked with a leading "@".
--   * Unread conversations are marked with a leading "*" so they're greppable.
--
-- Every buffer line maps to the group (and, for message lines, the message) it
-- belongs to, so actions under the cursor know exactly what to operate on.
-- TTS is intentionally NOT bound here — the user's nvim already binds <leader>t.

local config = require("lull.config")
local store = require("lull.store")
local actions = require("lull.actions")

local M = {}

M.state = {
  buf = nil, ---@type integer?
  win = nil, ---@type integer?
  timer = nil, ---@type uv_timer_t?
  groups = {}, ---@type table[]  last-rendered groups
  -- line (1-indexed) -> { group = <group>, message = <msg>|nil }
  line_ctx = {},
}

local function fmt_time(ts)
  if not ts or ts == 0 then
    return ""
  end
  return os.date("%a %H:%M", ts)
end

local function fmt_reactions(reactions)
  if not reactions or #reactions == 0 then
    return ""
  end
  local parts = {}
  for _, r in ipairs(reactions) do
    parts[#parts + 1] = ":" .. r.name .. ": " .. r.count
  end
  return "        [" .. table.concat(parts, "  ") .. "]"
end

-- Render one conversation group into `lines` and populate `line_ctx`.
local function render_group(lines, ctx, group)
  local function push(text, entry)
    lines[#lines + 1] = text
    ctx[#lines] = entry
  end

  local pinned = store.is_pinned(group.team_id, group.id)
  local unread = (group.unread and group.unread > 0)
  local mark = pinned and "@ " or (unread and "* " or "  ")
  local kind = ({ dm = "DM", mpim = "Group", channel = "Channel", thread = "Thread" })[group.kind]
    or "Conv"
  local badge = unread and (" (" .. group.unread .. " unread)") or ""
  local ws = "  [" .. (group.workspace or "?") .. "]"

  push(mark .. kind .. ": " .. group.title .. badge .. ws, { group = group })

  for _, m in ipairs(group.messages or {}) do
    local when = fmt_time(m.ts)
    local header = "    " .. m.author .. (when ~= "" and ("  ·  " .. when) or "")
    push(header, { group = group, message = m })
    for _, bodyline in ipairs(vim.split(m.text or "", "\n", { plain = true })) do
      push("        " .. bodyline, { group = group, message = m })
    end
    local rx = fmt_reactions(m.reactions)
    if rx ~= "" then
      push(rx, { group = group, message = m })
    end
  end
  push("", nil)
end

-- Split rendered groups into favorite sections + the remainder.
local function build_lines(groups)
  local lines, ctx = {}, {}
  local function push(text, entry)
    lines[#lines + 1] = text
    ctx[#lines] = entry
  end

  push("lull — conversations you care about", nil)
  push(string.rep("─", 44), nil)
  push("", nil)

  if #groups == 0 then
    push("(nothing to show — all caught up, or everything is hidden)", nil)
    return lines, ctx
  end

  -- Index groups by id per team for favorite lookups.
  local by_key = {}
  for _, g in ipairs(groups) do
    by_key[g.team_id .. "/" .. g.id] = g
  end

  -- Which group ids are claimed by any favorite group (per team), so we can
  -- omit them from the general list below.
  local claimed = {}

  -- Favorite sections. Favorites live per-team; iterate every team we have.
  local teams = {}
  for _, g in ipairs(groups) do
    teams[g.team_id] = true
  end
  local rendered_any_fav = false
  for team_id in pairs(teams) do
    for _, fav in ipairs(store.favorites(team_id)) do
      local members = {}
      for _, id in ipairs(fav.ids or {}) do
        local g = by_key[team_id .. "/" .. id]
        if g then
          members[#members + 1] = g
          claimed[team_id .. "/" .. id] = true
        end
      end
      if #members > 0 then
        rendered_any_fav = true
        push("★ " .. fav.name, nil)
        push(string.rep("·", 30), nil)
        for _, g in ipairs(members) do
          render_group(lines, ctx, g)
        end
      end
    end
  end
  if rendered_any_fav then
    push("", nil)
    push("— everything else —", nil)
    push("", nil)
  end

  for _, g in ipairs(groups) do
    if not claimed[g.team_id .. "/" .. g.id] then
      render_group(lines, ctx, g)
    end
  end
  return lines, ctx
end

-- Reuse the user's `tts` script for lull's own announcements (unread counts,
-- action confirmations). This is separate from <leader>t message reading.
local function announce(text)
  if not text or text == "" then
    return
  end
  local tmp = vim.fn.tempname()
  vim.fn.writefile(vim.split(text, "\n", { plain = true }), tmp)
  vim.fn.jobstart({ "sh", "-c", 'tts "$1" < "$2"; rm -f "$2"', "_", "8", tmp })
end

local function set_buf_lines(groups)
  local buf = M.state.buf
  local lines, ctx = build_lines(groups)
  M.state.line_ctx = ctx
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

-- Context (group + optional message) under the cursor, or nil.
local function ctx_here()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  return M.state.line_ctx[lnum]
end

local function group_here()
  local c = ctx_here()
  return c and c.group or nil
end

-- Provider dispatch.
local function get_provider()
  local name = config.active_provider()
  return require("lull.providers." .. name), name
end

function M.refresh(opts)
  opts = opts or {}
  if not (M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf)) then
    return
  end
  local provider, name = get_provider()
  provider.fetch(function(groups, err)
    vim.schedule(function()
      if not (M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf)) then
        return
      end
      if err and (not groups or #groups == 0) then
        M.state.groups = {}
        set_buf_lines({})
        vim.bo[M.state.buf].modifiable = true
        vim.api.nvim_buf_set_lines(M.state.buf, -1, -1, false, {
          "",
          "  [" .. name .. " error] " .. err,
        })
        vim.bo[M.state.buf].modifiable = false
        return
      end
      M.state.groups = groups or {}
      set_buf_lines(M.state.groups)
      if opts.announce then
        local unread = 0
        for _, g in ipairs(M.state.groups) do
          unread = unread + (g.unread or 0)
        end
        announce(unread > 0 and (unread .. " unread messages") or "No unread messages")
      end
    end)
  end)
end

-- Move cursor to the next/prev conversation header and speak nothing (the
-- user's own <leader>t reads the line). dir is 1 or -1.
local function jump_group(dir)
  local buf = M.state.buf
  if not buf then
    return
  end
  local cur = vim.api.nvim_win_get_cursor(0)[1]
  local total = vim.api.nvim_buf_line_count(buf)
  local function is_group_header(l)
    local c = M.state.line_ctx[l]
    return c and c.group and not c.message
  end
  local l = cur + dir
  while l >= 1 and l <= total do
    if is_group_header(l) then
      vim.api.nvim_win_set_cursor(0, { l, 0 })
      return
    end
    l = l + dir
  end
end

--- Actions bound to keymaps -------------------------------------------------

local function act_toggle_pin()
  local g = group_here()
  if not g then
    return
  end
  local now = store.toggle_pinned(g.team_id, g.id)
  vim.notify("lull: " .. (now and "pinned " or "unpinned ") .. g.title)
  set_buf_lines(M.state.groups)
end

local function act_toggle_hide()
  local g = group_here()
  if not g then
    return
  end
  local now = store.toggle_hidden(g.team_id, g.id)
  vim.notify("lull: " .. (now and "hid " or "unhid ") .. g.title)
  if now then
    -- Drop it from the in-memory list immediately so it disappears without a
    -- full network refresh.
    local kept = {}
    for _, x in ipairs(M.state.groups) do
      if not (x.team_id == g.team_id and x.id == g.id) then
        kept[#kept + 1] = x
      end
    end
    M.state.groups = kept
  end
  set_buf_lines(M.state.groups)
end

local function act_unhide_all()
  -- Unhide across every team currently visible plus any others in state.
  local teams = {}
  for _, g in ipairs(M.state.groups) do
    teams[g.team_id] = true
  end
  for team_id in pairs(teams) do
    store.unhide_all(team_id)
  end
  vim.notify("lull: unhid all; refreshing")
  M.refresh({})
end

local function act_favorite()
  local g = group_here()
  if not g then
    return
  end
  local existing = store.favorite_group_names(g.team_id)
  local prompt = "Favorite group"
  if #existing > 0 then
    prompt = prompt .. " (" .. table.concat(existing, ", ") .. ")"
  end
  vim.ui.input({ default = config.options.default_favorite_group, prompt = prompt .. ": " }, function(name)
    if not name or name == "" then
      return
    end
    local now = store.toggle_favorite(g.team_id, name, g.id)
    vim.notify("lull: " .. (now and "added to " or "removed from ") .. "★" .. name)
    set_buf_lines(M.state.groups)
  end)
end

local function act_mark_read()
  local g = group_here()
  if not g then
    return
  end
  actions.mark_read(g, function(ok, err)
    vim.schedule(function()
      if ok then
        g.unread = 0
        set_buf_lines(M.state.groups)
        vim.notify("lull: marked read — " .. g.title)
      else
        vim.notify("lull: mark failed — " .. tostring(err), vim.log.levels.ERROR)
      end
    end)
  end)
end

local function act_react()
  local c = ctx_here()
  if not (c and c.message) then
    vim.notify("lull: put the cursor on a message to react", vim.log.levels.WARN)
    return
  end
  vim.ui.input({ prompt = "Emoji name (no colons): " }, function(name)
    if not name or name == "" then
      return
    end
    name = name:gsub(":", "")
    actions.react(c.group, c.message, name, true, function(ok, err)
      vim.schedule(function()
        if ok then
          vim.notify("lull: reacted :" .. name .. ":")
          M.refresh({})
        else
          vim.notify("lull: react failed — " .. tostring(err), vim.log.levels.ERROR)
        end
      end)
    end)
  end)
end

local function act_reply()
  local c = ctx_here()
  local g = c and c.group
  if not g then
    return
  end
  vim.ui.input({ prompt = "Reply to " .. g.title .. ": " }, function(text)
    if not text or text == "" then
      return
    end
    -- If cursor is on a threaded message inside a channel, reply in-thread.
    local thread_ts = g.thread_ts
    actions.post(g, text, thread_ts, function(ok, err)
      vim.schedule(function()
        if ok then
          vim.notify("lull: sent")
          M.refresh({})
        else
          vim.notify("lull: send failed — " .. tostring(err), vim.log.levels.ERROR)
        end
      end)
    end)
  end)
end

local function act_edit()
  local c = ctx_here()
  if not (c and c.message) then
    return
  end
  if c.message.author ~= "you" then
    vim.notify("lull: can only edit your own messages", vim.log.levels.WARN)
    return
  end
  vim.ui.input({ prompt = "Edit: ", default = c.message.text }, function(text)
    if not text then
      return
    end
    actions.edit(c.group, c.message, text, function(ok, err)
      vim.schedule(function()
        if ok then
          M.refresh({})
        else
          vim.notify("lull: edit failed — " .. tostring(err), vim.log.levels.ERROR)
        end
      end)
    end)
  end)
end

local function act_delete()
  local c = ctx_here()
  if not (c and c.message) then
    return
  end
  if c.message.author ~= "you" then
    vim.notify("lull: can only delete your own messages", vim.log.levels.WARN)
    return
  end
  vim.ui.select({ "yes", "no" }, { prompt = "Delete this message?" }, function(choice)
    if choice ~= "yes" then
      return
    end
    actions.delete(c.group, c.message, function(ok, err)
      vim.schedule(function()
        if ok then
          M.refresh({})
        else
          vim.notify("lull: delete failed — " .. tostring(err), vim.log.levels.ERROR)
        end
      end)
    end)
  end)
end

-- Escape hatch: open the conversation/message in the real Slack app or web.
local function act_open()
  local c = ctx_here()
  local g = c and c.group
  if not g then
    return
  end
  actions.permalink(g, c and c.message, function(url)
    vim.schedule(function()
      vim.system({ config.opener(), url }, { detach = true })
      vim.notify("lull: opening in Slack — " .. url)
    end)
  end)
end

local function act_toggle_scan()
  config.options.scan_threads = not config.options.scan_threads
  vim.notify("lull: thread scan " .. (config.options.scan_threads and "on" or "off") .. "; refreshing")
  M.refresh({})
end

local function setup_keymaps(buf)
  local p = config.options.prefix
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, desc = "lull: " .. desc })
  end
  -- Prefixed action group (which-key friendly via desc).
  map(p .. "p", act_toggle_pin, "pin/unpin conversation")
  map(p .. "h", act_toggle_hide, "hide/unhide conversation")
  map(p .. "u", act_unhide_all, "unhide all")
  map(p .. "f", act_favorite, "add/remove favorite group")
  map(p .. "m", act_mark_read, "mark conversation read")
  map(p .. "e", act_react, "react to message (emoji)")
  map(p .. "r", act_reply, "reply / send message")
  map(p .. "c", act_edit, "edit your message")
  map(p .. "d", act_delete, "delete your message")
  map(p .. "o", act_open, "open in Slack (escape hatch)")
  map(p .. "s", act_toggle_scan, "toggle thread scan")
  map(p .. "R", function() M.refresh({ announce = true }) end, "refresh")
  -- Navigation + close (unprefixed, conventional).
  map("]m", function() jump_group(1) end, "next conversation")
  map("[m", function() jump_group(-1) end, "previous conversation")
  map("q", M.close, "close")
end

local function start_timer()
  local interval = config.options.refresh_interval_ms or 0
  if interval <= 0 then
    return
  end
  local timer = vim.uv.new_timer()
  timer:start(interval, interval, function()
    vim.schedule(function()
      M.refresh({})
    end)
  end)
  M.state.timer = timer
end

function M.close()
  if M.state.timer then
    M.state.timer:stop()
    M.state.timer:close()
    M.state.timer = nil
  end
  if M.state.win and vim.api.nvim_win_is_valid(M.state.win) then
    vim.api.nvim_win_close(M.state.win, true)
  end
  M.state.win = nil
end

function M.open()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    if not (M.state.win and vim.api.nvim_win_is_valid(M.state.win)) then
      vim.cmd("tabnew")
      M.state.win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(M.state.win, M.state.buf)
    end
    M.refresh({ announce = true })
    return
  end

  local buf = vim.api.nvim_create_buf(false, true)
  M.state.buf = buf
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "lull"
  vim.api.nvim_buf_set_name(buf, "lull://conversations")

  vim.cmd("tabnew")
  M.state.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M.state.win, buf)
  vim.wo[M.state.win].wrap = true
  vim.wo[M.state.win].linebreak = true
  vim.wo[M.state.win].number = false
  vim.wo[M.state.win].relativenumber = false
  vim.wo[M.state.win].cursorline = true

  setup_keymaps(buf)
  set_buf_lines({}) -- placeholder while first fetch runs
  M.refresh({ announce = true })
  start_timer()
end

return M
