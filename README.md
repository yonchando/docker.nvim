# docker.nvim

A Neovim side panel for browsing Docker **containers**, **images**, **volumes** and **networks**, built with [nui.nvim](https://github.com/MunifTanjim/nui.nvim).

- `:Docker` toggles a right-side panel with collapsible headers
- Expanding a header runs `docker` in the background, shows a spinner, then lists the results
- Containers expand further into **Ports**, **Networks**, **Volumes** and **Env**

> Work in progress. See `CLAUDE.md` for the build plan.

## Requirements

- Neovim ≥ 0.10 (≥ 0.12 for `vim.pack`)
- [nui.nvim](https://github.com/MunifTanjim/nui.nvim)
- `docker` CLI on `$PATH`
- A [Nerd Font](https://www.nerdfonts.com) for the title and help icons

## Installation

### vim.pack (built-in, Neovim ≥ 0.12)

```lua
vim.pack.add({
    "https://github.com/MunifTanjim/nui.nvim",
    "https://github.com/yonchando/docker.nvim",
})
require("docker").setup({})
```

### lazy.nvim

```lua
{
    "yonchando/docker.nvim",
    dependencies = { "MunifTanjim/nui.nvim" },
    cmd = "Docker",
    opts = {},
}
```

`setup()` is optional; the defaults are used without it.

## Configuration

```lua
require("docker").setup({
    width = 40, -- columns, or a percentage of the editor: "33%"
    position = "right", -- "right" | "left"
    spinner = {
        frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
        interval = 80,
    },
    sections = { "containers", "images", "volumes", "networks" },
})
```

`width` takes a column count or a percentage string such as `"33%"` (0 < N ≤ 100), resolved against the editor width when the panel opens.

Lists (`sections`, `spinner.frames`) replace the defaults instead of merging, e.g. `sections = { "containers" }` shows only containers. Invalid options and unknown keys are reported in one warning and fall back to their defaults.

## Usage

| Key / Command | Action |
| --- | --- |
| `:Docker` | Toggle the panel |
| `<CR>` / `o` | Expand or collapse the node |
| `R` | Refresh the node's section or container |
| `?` | Show keymaps in a float (`q` / `<Esc>` / `?` closes) |
| `q` | Close the panel |

See `:help docker` and `:checkhealth docker`.
