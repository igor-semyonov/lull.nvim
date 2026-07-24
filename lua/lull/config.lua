-- Config, token discovery, multi-workspace resolution. Dependency-free so lull
-- loads before any token exists. A ".gov" token filename selects slack-gov.com.

local M = {}

---@class LullConfig
local defaults = {
	provider = "auto", ---@type "auto"|"slack"|"demo"  -- auto: slack if a token resolves, else demo

	-- Explicit tokens, highest priority. Each: { name, token, gov?, api_base? }.
	workspaces = nil, ---@type table[]?

	-- One xoxp token per file; filename = label. "%s" = $XDG_CONFIG_HOME or ~/.config.
	token_dir = "%s/lull/tokens",

	prefix = "<leader>i",

	refresh_interval_ms = 60000, -- 0 disables
	per_conversation = 8,
	max_conversations = 100,

	scan_threads = false, -- derive active threads from channels (reply_count>0)
	scan_channels = nil, ---@type string[]?  -- nil = all joined

	unread_only = false,

	open_cmd = nil, ---@type string?  -- default: xdg-open (linux) / open (macOS)

	-- "%s" expands to stdpath("state").
	state_file = "%s/lull/state.json",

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

function M.state_path()
	return M.options.state_file:format(vim.fn.stdpath("state"))
end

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

-- List of { name, token, gov, api_base }; {} when none configured.
function M.resolve_workspaces()
	-- Explicit workspaces from setup() win outright.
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

	-- Token directory: one file per workspace, filename is the label.
	local dir = M.options.token_dir:format(config_base())
	local out = {}
	if vim.fn.isdirectory(dir) == 1 then
		for name, kind in vim.fs.dir(dir) do
			if kind == "file" then
				local tok, api_base = read_token_file(vim.fs.joinpath(dir, name))
				if tok ~= "" then
					local gov = name:match("%.gov$") ~= nil -- "<label>.gov" = GovSlack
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

function M.active_provider()
	if M.options.provider == "auto" then
		return #M.resolve_workspaces() > 0 and "slack" or "demo"
	end
	return M.options.provider
end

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
