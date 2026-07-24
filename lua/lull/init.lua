-- lull.nvim — a calm, zoomable, speak-aloud surface for the Slack conversations
-- you care about, across one or more workspaces (including GovSlack).
--
--   require("lull").setup({ ... })   -- optional
--   :Lull                            -- open the conversation buffer

local M = {}

---@param opts LullConfig?
function M.setup(opts)
	require("lull.config").setup(opts)
end

function M.open()
	require("lull.ui").open()
end

function M.close()
	require("lull.ui").close()
end

function M.refresh()
	require("lull.ui").refresh({ announce = true })
end

function M.toggle_scan()
	local config = require("lull.config")
	config.options.scan_threads = not config.options.scan_threads
	require("lull.ui").refresh({})
	return config.options.scan_threads
end

return M
