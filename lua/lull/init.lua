-- lull.nvim — a calm, zoomable, speak-aloud surface for the Slack
-- conversations you actually care about (DMs and threads).
--
-- Usage:
--   require("lull").setup({ ... })   -- optional; sensible defaults otherwise
--   :Lull                            -- open the conversation buffer
--
-- Providers: uses the real Slack API when a token is resolvable
-- (see lull.config.resolve_token), otherwise falls back to offline demo data
-- so the UI is testable with zero setup.

local M = {}

---@param opts SlackierConfig?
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

return M
