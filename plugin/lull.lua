-- Command registration for lull.nvim. Loaded automatically from plugin/ on
-- startup (both by nix-provisioned config_directory and standard runtimepath).
if vim.g.loaded_lull then
  return
end
vim.g.loaded_lull = true

vim.api.nvim_create_user_command("Lull", function()
  require("lull").open()
end, { desc = "Open lull: conversations you care about" })

vim.api.nvim_create_user_command("LullRefresh", function()
  require("lull").refresh()
end, { desc = "Refresh lull conversations" })

vim.api.nvim_create_user_command("LullClose", function()
  require("lull").close()
end, { desc = "Close lull" })

vim.api.nvim_create_user_command("LullToggleScan", function()
  local on = require("lull").toggle_scan()
  vim.notify("lull: thread scan " .. (on and "on" or "off"))
end, { desc = "Toggle lull thread scanning" })
