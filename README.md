# docker.nvim

A Neovim side panel for browsing Docker **containers**, **images**, **volumes** and **networks**, built with [nui.nvim](https://github.com/MunifTanjim/nui.nvim).

```
󰡨 Docker                                         󰘥 Help <?>

▾ Containers (5)
  ▾ 󰗠 docker-env-otel-1 (Up 19 minutes)
      Image: otel/opentelemetry-collector-contrib
    ▾ Ports (3)
        4317 → 4317/tcp
        4318 → 4318/tcp
        55679/tcp (not published)
    ▸ Networks (1)
    ▸ Volumes (2)
    ▸ Env (3)
  ▸ 󰅙 docker-env-pgsql-1 (Exited (255) 3 hours ago)
▾ Images (13)
    󰗠 postgres:latest (650MB)
    󰝦 nginx:alpine (103MB)
▸ Volumes
▸ Networks
```

- `:Docker` toggles a side panel with collapsible headers, and it survives `:bd`, `:q` and friends
- Opening the panel loads all four lists in the background (≈0.2s, never blocks Neovim), so headers show their counts right away; reopening within `reuse_seconds` reuses them, and `load_on_open = false` loads on expand instead
- Containers show a state icon (󰗠 running, 󰅙 exited) and their status in grey
- Images show whether a container uses them (󰗠 in use, 󰝦 unused) and their size in grey
- Every icon is configurable (`icons` in `setup()`)
- Containers expand into their **Image**, **Ports**, **Networks**, **Volumes** and **Env** (from `docker inspect`)
- Results are cached; `R` refreshes the section or container under the cursor
- Errors (daemon down, permission denied, …) show inline under the header
- Start, stop, restart and remove containers, follow their logs in a split, and open a shell in them
- Remove images
- Start / restart and `compose up` stream their output into a bottom **docker-console** split (`c` / `:DockerConsole` toggles it, `<C-c>` cancels); a running command keeps its spinner when you close and reopen a panel, and quitting Neovim cancels commands still in progress
- `?` shows the keymaps
- `:DockerCompose` opens a **Docker-Compose** panel for the compose file in the current buffer (any name; validated with `docker compose config`): its **Services** with state, `s` runs `docker compose up -d <service>` (skipped when it is already running), `r` restarts it (`down` then `up -d`)

## Requirements

- Neovim ≥ 0.10 (≥ 0.12 for `vim.pack`)
- [nui.nvim](https://github.com/MunifTanjim/nui.nvim)
- `docker` CLI on `$PATH` (`:Docker` warns and stays closed without it; on WSL enable Docker Desktop's WSL integration)
- For `:DockerCompose`: the `docker compose` plugin, or the standalone `docker-compose`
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
    width = 65, -- columns, or a percentage of the editor: "33%"
    position = "right", -- "right" | "left"
    spinner = {
        frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
        interval = 80,
    },
    sections = { "containers", "images", "volumes", "networks" },
    load_on_open = true, -- load all sections when the panel opens (false: on first expand)
    reuse_seconds = 10, -- reopen within 10s reuses results (0 = always reload)
    logs = { height = 15, tail = 200 }, -- logs split height, history lines before following
    shell = { height = 15 }, -- container shell split height
    console = { enabled = true, height = 12 }, -- bottom output split for start/restart/compose up
    icons = { -- "" hides an icon; defaults need a Nerd Font
        docker = "󰡨",
        help = "󰘥",
        collapsed = "▸",
        expanded = "▾",
        state = {
            running = "󰗠", -- running container, image in use
            exited = "󰅙", -- exited/dead container
            paused = "󰏦", -- paused/restarting container
            other = "󰝦", -- created/other container, unused image
        },
    },
})
```

`width` takes a column count or a percentage string such as `"33%"` (0 < N ≤ 100), resolved against the editor width when the panel opens.

Lists (`sections`, `spinner.frames`) replace the defaults instead of merging, e.g. `sections = { "containers" }` shows only containers. Invalid options and unknown keys are reported in one warning and fall back to their defaults.

## Usage

| Key / Command | Action |
| --- | --- |
| `:Docker` | Toggle the panel |
| `<CR>` / `o` | Expand or collapse the node |
| `R` | Refresh the container (on its lines) or the section under the cursor |
| `?` | Show keymaps in a float (`q` / `<Esc>` / `?` closes) |
| `s` / `x` / `r` | Start (skipped when already running) / stop / restart the container under the cursor, or every container in a visual selection |
| `d` | Remove the container(s) or image(s) under the cursor or in the visual selection (asks once; running containers are force-removed, images in use are not; a selection with both removes only the containers) |
| `l` | Follow the container's logs in a split (`q` closes it) |
| `T` | Open a shell (`docker exec -it … sh`) in the running container, in a bottom split (`exit` closes it, or `<C-\><C-n>` then `q`) |
| `p` | Prune the section under the cursor: stopped containers, dangling images, unused anonymous volumes or unused networks (asks first) |
| `c` | Toggle the docker-console output split (`q` closes it, `<C-c>` cancels the running command) |
| `:DockerConsole` | Toggle the docker-console split from anywhere |
| `q` | Close the panel |

Compose panel (`:DockerCompose` from a saved compose file):

| Key / Command | Action |
| --- | --- |
| `:DockerCompose` | Toggle the panel (from another compose file: switch to it) |
| `l` | Follow the service's logs (`docker compose logs -f`) in a split (`q` closes it) |
| `<C-c>` | Cancel the running `up` / restart of the service under the cursor |
| `<CR>` / `o` | Expand or collapse Services |
| `R` | Reload services and their state |
| `s` | `docker compose up -d` the service under the cursor (output in the console) |
| `r` | Restart it: `docker compose down <service>`, then `up -d` |
| `c` | Toggle the docker-console output split |
| `?` / `q` | Keymaps / close |

See `:help docker` and `:checkhealth docker`.

## Development

Headless tests live in `tests/` (plain Lua scripts, no test framework needed):

```sh
tests/run.sh                 # all tests; docker ones are skipped without a running daemon
tests/run.sh config spinner  # selected tests (tests/test_<name>.lua)
tests/run.sh --actions       # also exercise start/stop/rm on a throwaway `docker-nvim-test` container
```

`nui.nvim` is found automatically (lazy.nvim / `vim.pack` paths), or set `NUI=/path/to/nui.nvim`.
