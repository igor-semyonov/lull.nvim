# lull.nvim

A calm, zoomable, speak-aloud surface for the Slack conversations you actually care about.

## Install

Install with your preferred method. This plugin is developed against Nix, so wire it into your Neovim flake the way you already provision plugins.

## Setup

```lua
require("lull").setup({
  provider = "auto",
  workspaces = nil,
  token_dir = "%s/lull/tokens",
  prefix = "<leader>i",
  refresh_interval_ms = 60000,
  per_conversation = 8,
  max_conversations = 100,
  scan_threads = false,
  scan_channels = nil,
  unread_only = false,
  open_cmd = nil,
  state_file = "%s/lull/state.json",
  default_favorite_group = "favorites",
})
```

Then run `:Lull` to open the conversation buffer.

## License

MIT. See [LICENSE](LICENSE).
