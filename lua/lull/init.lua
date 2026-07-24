-- lull.nvim — a calm, zoomable, speak-aloud surface for the Slack
-- conversations you actually care about, across one or more workspaces
-- (including GovSlack).
--
-- Usage:
--   require("lull").setup({ ... })   -- optional; sensible defaults otherwise
--   :Lull                            -- open the conversation buffer
--
-- Providers: uses the real Slack API when any token is resolvable
-- (see lull.config.resolve_workspaces), otherwise falls back to offline demo
-- data so the UI is usable with zero setup.
--
-- Curation (hidden / pins / favorite groups) is stored LOCALLY — Slack has no
-- API for these concepts — and never touches your Slack account. See
-- lull.store for where state lives.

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

-- Toggle deriving active threads from your channels (in addition to pinned).
function M.toggle_scan()
  local config = require("lull.config")
  config.options.scan_threads = not config.options.scan_threads
  require("lull.ui").refresh({})
  return config.options.scan_threads
end

return M
