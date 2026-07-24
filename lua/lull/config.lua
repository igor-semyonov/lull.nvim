-- lull configuration + token discovery.
--
-- Everything here is intentionally dependency-free so the plugin loads even
-- before a Slack token exists (demo mode). Token resolution is lazy and
-- ordered from most explicit to least.

local M = {}

---@class SlackierConfig
local defaults = {
  -- "auto" picks slack when a token is found, else demo.
  provider = "auto", ---@type "auto"|"slack"|"demo"
  -- Explicit token. Prefer leaving nil and using $SLACK_TOKEN or the token
  -- file so credentials never live in your (version-controlled) nvim config.
  token = nil, ---@type string?
  -- Path checked when token/env are unset. `%s` is $XDG_CONFIG_HOME or ~/.config.
  token_file = "%s/lull/token",
  -- Auto-refresh cadence while the buffer is open. Set to 0 to disable.
  refresh_interval_ms = 60000,
  -- Max messages pulled per conversation.
  per_conversation = 8,
  -- Speaking speed passed as $1 to the `tts` script (see plugin/tts.lua).
  tts_speed = 8,
  -- Only surface conversations with unread activity.
  unread_only = false,
}

M.options = vim.deepcopy(defaults)

---@param opts SlackierConfig?
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
end

-- Resolve a Slack token without ever logging it. Returns token or nil.
function M.resolve_token()
  if M.options.token and M.options.token ~= "" then
    return M.options.token
  end
  local env = vim.env.SLACK_TOKEN
  if env and env ~= "" then
    return env
  end
  local base = vim.env.XDG_CONFIG_HOME
  if not base or base == "" then
    base = vim.fs.joinpath(vim.env.HOME or "", ".config")
  end
  local path = M.options.token_file:format(base)
  if vim.fn.filereadable(path) == 1 then
    local lines = vim.fn.readfile(path)
    local tok = (lines[1] or ""):gsub("%s+$", "")
    if tok ~= "" then
      return tok
    end
  end
  return nil
end

-- Which provider to actually use, honoring "auto".
function M.active_provider()
  if M.options.provider == "auto" then
    return M.resolve_token() and "slack" or "demo"
  end
  return M.options.provider
end

return M
