# docker.nvim

A Neovim Lua plugin. `:Docker` toggles a right-side nui.nvim panel with collapsible headers: **Containers, Images, Volumes, Networks**. Expanding a header runs `docker` asynchronously with an animated spinner, then lists the items. Containers expand into **Ports / Networks / Volumes / Env** (from `docker inspect`).

The plugin is built **one step at a time, when the user asks**. Do only the requested step, then tick it below.

## Requirements
- Neovim ≥ 0.10 (`vim.system`); vim.pack install needs ≥ 0.12
- `MunifTanjim/nui.nvim` (`nui.split`, `nui.tree`, `nui.line`)
- `docker` CLI

## Layout
```
plugin/docker.lua        load guard + :Docker → require("docker").toggle()
lua/docker/init.lua      public API: setup, open, close, toggle
lua/docker/config.lua    defaults + options (works without setup())
lua/docker/cli.lua       async docker runner: vim.system + vim.schedule, JSON-lines parse
lua/docker/sections.lua  section specs: id, title, docker args, format_item
lua/docker/inspect.lua   container inspect → ports/networks/volumes/env
lua/docker/health.lua    :checkhealth docker
lua/docker/ui/panel.lua  nui.split lifecycle, robust toggle
lua/docker/ui/tree.lua   nui.tree: headers → items → detail groups
lua/docker/ui/spinner.lua vim.uv timer frame animator
lua/docker/ui/help.lua   `?` keymap help float (nui.popup over the panel)
doc/docker.txt           :help docker
```

## Design
- **Panel:** `nui.split`, `relative = "editor"`, position/width from config (default right, 40; `"N%"` = percentage of editor, resolved by nui at open).
- **Robust toggle** (`ui/panel.lua`): never store "open" as a boolean. `is_open()` = split exists, its `winid` and `bufnr` are valid, **and** the window still shows that buffer. `open()` always creates a **fresh** NuiSplit. Buffer: `buftype=nofile`, `bufhidden=wipe`, `buflisted=false`, `modifiable=false`, `filetype=docker-panel`. Window: `winfixbuf` (blocks `:e` in the panel), `winfixwidth`.
  - `detach()` is idempotent: it clears the `DockerPanel` augroup, calls `spinner.stop_all()`, bumps `state.gen` and sets `split = nil`.
  - `close()` (`:Docker`/`q`) calls `detach()` **first**, so our autocmds don't fire again, then `pcall(split:unmount())`.
  - When the panel closes from outside (buffer-local `BufWipeout`/`BufDelete`/`BufUnload` or `WinClosed` on the panel's winid), `on_external_close` calls `detach()` and then a scheduled force-wipe of the buffer (`:bd` only unloads it). It **never closes windows**: after `:bd` in the last window, that window now holds another buffer. nui's own `QuitPre`/`WinClosed` handlers stay in place and are harmless.
  - Async work: capture `panel.generation()` before starting and drop the result if it changed. `panel.handles()` → `bufnr, winid` when open.
- **Config:** `config.setup(opts)` deep-merges over the defaults, but list options (`list_paths`: `sections`, `spinner.frames`) are replaced whole, because `tbl_deep_extend` would merge them index by index. Each option has a rule in `rules`; failures and unknown keys are collected, reported in one `vim.notify` WARN, and reset to the default. The function returns the error list. It uses hand-written checks instead of `vim.validate` because that API changed between 0.10 and 0.11+. A new option needs: a default, a rule, and docs.
- **State:** section data, inspect cache and expand state live in a module-level table outside the split, so reopening re-renders instantly.
- **Async:** `vim.system({ "docker", ... }, { text = true }, cb)`; wrap the callback in `vim.schedule` before any UI work. Output uses `--format '{{json .}}'` → `vim.json.decode` per line.
- **Spinner:** `vim.uv` timer (default 80ms), frames `⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`, shown on the loading node's line.
- **Commands:**
  | Section | Command | Shows |
  | --- | --- | --- |
  | containers | `docker ps -a` | Names, Image, Status |
  | images | `docker images` | Repository:Tag, Size |
  | volumes | `docker volume ls` | Name, Driver |
  | networks | `docker network ls` | Name, Driver |
- **Container details:** on first expand, `docker inspect <id>` (with a spinner) → groups:
  - Ports ← `NetworkSettings.Ports` / `HostConfig.PortBindings` (`0.0.0.0:8080 → 80/tcp`)
  - Networks ← `NetworkSettings.Networks` (`bridge  172.17.0.2`)
  - Volumes ← `Mounts[]` (`/data → /var/lib/x (volume, rw)`)
  - Env ← `Config.Env[]`

  Groups show counts, and empty groups show `(none)`. Cached per container id; `R` clears it.
- **Tree** (`ui/tree.lua`): one `NuiTree` per open panel (`state.tree`, dropped by `tree.reset()` from panel `detach()`). Expand state lives in `state.expanded[node.id]`, so it survives close/reopen and `:bd`.
  - Node ids: `section:<id>`. Header nodes get an empty children table `{}`, because nui's `node:expand()` is a no-op when children is nil.
  - `node.expandable` drives the ▸/▾ icon (custom `prepare_node`), independent of whether children exist yet.
  - Always pass the panel's `BUF_OPTIONS` into `NuiTree`; otherwise it sets `bufhidden=hide` and breaks the wipe-on-close cleanup.
  - `on_expand(node)` is the hook for loading (step 7).
  - Title node: id `title`, kind `title`, the first root node. Its `prepare_node` returns **2 lines** (`  Docker` … right-aligned `󰘥 Help <?>`, then a blank line), and it is not expandable. Padding uses the panel's window width. The panel's `WinResized` autocmd calls `tree.render()` (a full re-render re-prepares the title). The cursor starts on line 3 (the first section).
  - Highlights (all `default = true`): `DockerSection`/`DockerTitle` → Title; `DockerIcon`/`DockerTitleIcon`/`DockerHelpKey` → Special; `DockerHelpHint` → Comment.
- **Keymaps:** `KEYMAPS` in `ui/panel.lua` (`{ keys, desc, fn }`) is the only place to add panel mappings. `set_keymaps` maps them, and `panel.keymaps()` feeds the `?` float, so the help is always in sync.
- **Help float** (`ui/help.lua`): a `nui.popup` anchored to the panel window (`relative = { type = "win" }`, centred), with a rounded border titled " Keymaps ". nui draws the border as a separate float, so the content window is relative to the border window. `q`/`<Esc>`/`?` close it and return focus to the panel. `BufLeave`/`WinLeave` close it without stealing focus. Panel `detach()` calls `help.close()`, and it does nothing when the panel is narrower than 20 columns.
- **Mappings (panel buffer):** `<CR>`/`o` toggle, `?` help, `R` refresh (step 7), `q` close.

## Build steps
- [x] 1. **Structure:** module skeletons, `:Docker` command, config defaults, health check, vimdoc, README
- [x] 2. **Config + setup:** `vim.tbl_deep_extend` merge + validation (lists replace instead of merging; invalid → warn once + default)
- [x] 3. **Panel:** nui Split open/close/toggle, `q`, buffer options, robust toggle after `:bd`/`:bw`/`:q`
- [x] 4. **Tree with headers:** 4 collapsed headers (`▸`/`▾`), `<CR>`/`o` toggles
- [ ] 5. **Spinner:** animate the loading node; clean up on close
- [ ] 6. **CLI runner:** `vim.system` + `vim.schedule`, JSON lines, errors as an error child node
- [ ] 7. **Wire up:** expand → spinner → run → children → render; cache on collapse; `R` refresh
- [ ] 8. **Container details:** inspect → Ports / Networks / Volumes / Env collapsible groups
- [ ] 9. **Polish:** highlights (running green, exited gray), header counts, health, README
- [ ] 10. *(Optional)* actions: start/stop/rm/logs

## Conventions
- Lua, **4-space indent**, 120 columns, double quotes (`.stylua.toml`).
- Every module is `local M = {} ... return M`, with LuaLS annotations (`---@param`, `---@class`).
- Lazy-require inside functions in `init.lua`/`plugin/` so startup stays cheap.
- Never touch buffers/windows from a `vim.system` callback without `vim.schedule`.
- **Keep docs in sync on every step:** when config defaults, mappings, commands or the API change, update `doc/docker.txt`, `README.md` and this file together.

## Verify
```sh
# loads without errors
nvim --headless -u NONE --cmd "set rtp+=." -c "lua require('docker')" -c "qa"
# help tags build (no duplicate tags)
nvim --headless -u NONE -c "helptags doc" -c "qa"
```
Interactive: add the repo to rtp along with nui.nvim, then `:Docker`, `:help docker`, `:checkhealth docker`.
Toggle checks (step 3+): `:Docker`×3 toggles; `:Docker` → `:bd` in the panel → `:Docker` reopens one panel; the same with `:q` and `:bw`.
