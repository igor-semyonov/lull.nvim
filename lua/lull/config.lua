-- lull configuration, token discovery, and multi-workspace resolution.
--
-- Everything here is dependency-free so the plugin loads before any Slack token
-- exists (demo mode). Tokens are discovered lazily.
--
-- Multiple workspaces: lull reads one token per file from a token directory
-- (default ~/.config/lull/tokens/). The filename is the workspace label. A
-- GovSlack workspace is marked by a ".gov" filename suffix (e.g. "work.gov"),
-- which switches its API base to slack-gov.com. You may also put the API base
-- on the token file's second line to override entirely.

local M = {}

---@class LullConfig
local defaults = {
  -- "auto" uses slack when any token resolves, else demo.
  provider = "auto", ---@type "auto"|"slack"|"demo"

  -- Explicit tokens, highest priority. Each: { name, token, gov?, api_base? }.
  -- Prefer the token_dir so credentials never live in your nvim config repo.
  workspaces = nil, ---@type table[]?

  -- Directory of token files (one xoxp token per file; filename = label).
  -- "%s" expands to $XDG_CONFIG_HOME or ~/.config.
  token_dir = "%s/lull/tokens",

  -- Keymap prefix for all in-buffer lull actions. Buffer-local only.
  prefix = "<leader>i",

  -- Auto-refresh cadence while the buffer is open. 0 disables.
  refresh_interval_ms = 60000,
  -- Max messages pulled per conversation.
  per_conversation = 8,
  -- Max conversations pulled per workspace (before hide/pin filtering).
  max_conversations = 100,

  -- Thread discovery. Pinned threads are always shown; when scan_threads is on,
  -- lull also derives active threads from channels you're in (reply_count>0).
  scan_threads = false,
  -- Only scan these channels for threads when scanning (nil = all joined).
  scan_channels = nil, ---@type string[]?

  -- Only surface conversations with unread activity.
  unread_only = false,

  -- Command used to open the "escape hatch" Slack web/app link.
  open_cmd = nil, ---@type string?  -- default: xdg-open (linux) / open (macOS)

  -- Where local curation state (hidden/pins/favorites) is stored.
  -- "%s" expands to stdpath("state").
  state_file = "%s/lull/state.json",

  -- Default favorite group offered when favoriting without naming a group.
  default_favorite_group = "favorites",
}

M.options = vim.deepcopy(defaults)

---@param opts LullConfig?
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
end

local function config_base()
  local base = vim.env.XDG_CONFIG_HOME
  if not base or base == "" then
    base = vim.fs.joinpath(vim.env.HOME or "", ".config")
  end
  return base
end

-- Absolute path to the local state file.
function M.state_path()
  return M.options.state_file:format(vim.fn.stdpath("state"))
end

-- Slack Web API base for a workspace descriptor.
local NORMAL_API = "https://slack.com/api/"
local GOV_API = "https://slack-gov.com/api/"

function M.api_base(ws)
  if ws.api_base and ws.api_base ~= "" then
    return ws.api_base
  end
  return ws.gov and GOV_API or NORMAL_API
end

local function read_token_file(path)
  local lines = vim.fn.readfile(path)
  local tok = (lines[1] or ""):gsub("%s+$", "")
  local api_base = (lines[2] or ""):gsub("%s+$", "")
  if api_base == "" then
    api_base = nil
  end
  return tok, api_base
end

-- Resolve the list of workspace descriptors: { name, token, gov, api_base }.
-- Never logs token contents. Returns {} when none are configured.
function M.resolve_workspaces()
  -- 1) Explicit workspaces from setup() win outright.
  if M.options.workspaces and #M.options.workspaces > 0 then
    local out = {}
    for _, w in ipairs(M.options.workspaces) do
      if w.token and w.token ~= "" then
        out[#out + 1] = {
          name = w.name or "workspace",
          token = w.token,
          gov = w.gov or false,
          api_base = w.api_base,
        }
      end
    end
    return out
  end

  -- 2) Token directory: one file per workspace, filename is the label.
  local dir = M.options.token_dir:format(config_base())
  local out = {}
  if vim.fn.isdirectory(dir) == 1 then
    for name, kind in vim.fs.dir(dir) do
      if kind == "file" then
        local tok, api_base = read_token_file(vim.fs.joinpath(dir, name))
        if tok ~= "" then
          -- "<label>.gov" marks a GovSlack workspace.
          local gov = name:match("%.gov$") ~= nil
          local label = name:gsub("%.gov$", "")
          out[#out + 1] = { name = label, token = tok, gov = gov, api_base = api_base }
        end
      end
    end
    table.sort(out, function(a, b)
      return a.name < b.name
    end)
  end
  return out
end

-- Which provider to actually use, honoring "auto".
function M.active_provider()
  if M.options.provider == "auto" then
    return #M.resolve_workspaces() > 0 and "slack" or "demo"
  end
  return M.options.provider
end

-- Command used to open a URL in the user's default handler.
function M.opener()
  if M.options.open_cmd and M.options.open_cmd ~= "" then
    return M.options.open_cmd
  end
  if vim.uv.os_uname().sysname == "Darwin" then
    return "open"
  end
  return "xdg-open"
end

return M
