-- lull UI: renders conversation groups into a plain, high-contrast scratch
-- buffer designed for heavy zoom + text-to-speech navigation.
--
-- Design choices for accessibility:
--   * One message = one contiguous block; a line->message index lets TTS speak
--     the whole message under the cursor rather than a wrapped visual fragment.
--   * No popups, no virtual text, no animation. Just lines you can zoom.
--   * Unread groups are marked with a leading "*" so they are audible/greppable.

local config = require("lull.config")

local M = {}

M.state = {
  buf = nil, ---@type integer?
  win = nil, ---@type integer?
  timer = nil, ---@type uv_timer_t?
  -- line (1-indexed) -> { text = spoken text for that message } for the
  -- message that "owns" that line. Blank/header lines map to nil.
  line_msg = {},
}

local function fmt_time(ts)
  if not ts or ts == 0 then
    return ""
  end
  return os.date("%a %H:%M", ts)
end

-- Build buffer lines + the line->message spoken-text index from groups.
local function build_lines(groups)
  local lines, line_msg = {}, {}
  local function push(text, spoken)
    lines[#lines + 1] = text
    line_msg[#lines] = spoken -- may be nil
  end

  push("lull — conversations you care about", nil)
  push(string.rep("─", 44), nil)
  push("", nil)

  if #groups == 0 then
    push("(nothing unread — you're all caught up)", "You're all caught up.")
    return lines, line_msg
  end

  for _, g in ipairs(groups) do
    local mark = (g.unread and g.unread > 0) and "* " or "  "
    local kind = g.kind == "dm" and "DM" or "Thread"
    local badge = (g.unread and g.unread > 0) and (" (" .. g.unread .. " unread)") or ""
    push(mark .. kind .. ": " .. g.title .. badge, nil)
    for _, m in ipairs(g.messages or {}) do
      local when = fmt_time(m.ts)
      local header = "    " .. m.author .. (when ~= "" and ("  ·  " .. when) or "")
      -- The spoken form for every line of this message: author + text.
      local spoken = m.author .. " said: " .. (m.text or "")
      push(header, spoken)
      -- Wrap body under an indent; each wrapped line maps to the same spoken text.
      for _, bodyline in ipairs(vim.split(m.text or "", "\n", { plain = true })) do
        push("        " .. bodyline, spoken)
      end
    end
    push("", nil)
  end
  return lines, line_msg
end

-- Speak arbitrary text by reusing the same `tts` script plugin/tts.lua drives.
-- Kept self-contained so lull does not hard-depend on the user's tts.lua.
local function speak(text)
  if not text or text == "" then
    return
  end
  local tmp = vim.fn.tempname()
  vim.fn.writefile(vim.split(text, "\n", { plain = true }), tmp)
  local speed = tostring(config.options.tts_speed or 8)
  -- tts reads stdin and takes speed as $1.
  vim.fn.jobstart({ "sh", "-c", 'tts "$1" < "$2"; rm -f "$2"', "_", speed, tmp })
end

local function speak_current()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local spoken = M.state.line_msg[lnum]
  if spoken then
    speak(spoken)
  else
    -- On a header/blank line, speak the line text itself (e.g. group title).
    speak(vim.api.nvim_get_current_line())
  end
end

-- Move cursor to the next/prev line that starts a new message (header line).
local function jump_message(dir)
  local buf = M.state.buf
  if not buf then
    return
  end
  local cur = vim.api.nvim_win_get_cursor(0)[1]
  local total = vim.api.nvim_buf_line_count(buf)
  local function is_header(l)
    -- A header owns a spoken value AND the line above it does not (start of msg).
    return M.state.line_msg[l] ~= nil and M.state.line_msg[l - 1] ~= M.state.line_msg[l]
  end
  local l = cur + dir
  while l >= 1 and l <= total do
    if is_header(l) then
      vim.api.nvim_win_set_cursor(0, { l, 0 })
      speak_current()
      return
    end
    l = l + dir
  end
end

local function set_buf_lines(groups)
  local buf = M.state.buf
  local lines, line_msg = build_lines(groups)
  M.state.line_msg = line_msg
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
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
      if err then
        set_buf_lines({})
        vim.bo[M.state.buf].modifiable = true
        vim.api.nvim_buf_set_lines(M.state.buf, -1, -1, false, {
          "",
          "  [" .. name .. " error] " .. err,
          "  Falling back to demo data works: :Lull uses demo without a token.",
        })
        vim.bo[M.state.buf].modifiable = false
        return
      end
      set_buf_lines(groups or {})
      if opts.announce then
        local unread = 0
        for _, g in ipairs(groups or {}) do
          unread = unread + (g.unread or 0)
        end
        speak(unread > 0 and (unread .. " unread messages") or "No unread messages")
      end
    end)
  end)
end

local function setup_keymaps(buf)
  local map = function(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, desc = desc })
  end
  map("<leader>t", speak_current, "lull: speak message under cursor")
  map("]m", function() jump_message(1) end, "lull: next message")
  map("[m", function() jump_message(-1) end, "lull: previous message")
  map("R", function() M.refresh({ announce = true }) end, "lull: refresh")
  map("q", M.close, "lull: close")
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
  -- Reuse an existing lull buffer if present.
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
