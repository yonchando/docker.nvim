# docker.nvim

A Neovim Lua plugin. `:DockerConsole` toggles the bottom output console. `:DockerCompose` opens a second panel for the compose file in the current buffer. `:Docker` toggles a right-side nui.nvim panel with collapsible headers: **Containers, Images, Volumes, Networks**. Opening the panel runs the four `docker … ls` commands asynchronously (spinners on the headers) so each header shows its count; expanding lists the items. Containers expand into **Ports / Networks / Volumes / Env** (from `docker inspect`).

The plugin is built **one step at a time, when the user asks**. Do only the requested step, then tick it below.

## Requirements
- Neovim ≥ 0.10 (`vim.system`); vim.pack install needs ≥ 0.12
- `MunifTanjim/nui.nvim` (`nui.split`, `nui.tree`, `nui.line`)
- `docker` CLI (`docker compose` plugin or standalone `docker-compose` for compose)

## Layout
```
plugin/docker.lua        load guard + :Docker / :DockerCompose / :DockerConsole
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
lua/docker/ui/console.lua bottom docker-console output split (start/restart/compose up)
lua/docker/actions.lua   container actions: start/stop/restart/remove/logs/shell; image remove
lua/docker/compose/init.lua   :DockerCompose: buffer check, validate, toggle/re-target
lua/docker/compose/cmd.lua    compose command: `docker compose` or `docker-compose` (cached)
lua/docker/compose/panel.lua  compose nui.split (same robust toggle), its KEYMAPS
lua/docker/compose/tree.lua   title + Services header + service lines, `s` up, `r` restart, `l` logs, `<C-c>` cancel
doc/docker.txt           :help docker
```

## Design
- **Panel:** `nui.split`, `relative = "editor"`, position/width from config (default right, 65; `"N%"` = percentage of editor, resolved by nui at open).
- **No docker:** `require("docker").open()`/`toggle()` warn (`cli.missing_message("docker")`) and open nothing when `docker` is not executable; closing always works. `tests/run.sh` puts `tests/bin/docker` (fake, always "daemon down") on PATH when docker is missing so panel tests still run.
- **Robust toggle** (`ui/panel.lua`): never store "open" as a boolean. `is_open()` = split exists, its `winid` and `bufnr` are valid, **and** the window still shows that buffer. `open()` always creates a **fresh** NuiSplit. Buffer: `buftype=nofile`, `bufhidden=wipe`, `buflisted=false`, `modifiable=false`, `filetype=docker-panel`. Window: `winfixbuf` (blocks `:e` in the panel), `winfixwidth`.
  - `detach()` is idempotent: it clears the `DockerPanel` augroup, calls `spinner.stop_all()`, bumps `state.gen` and sets `split = nil`.
  - `close()` (`:Docker`/`q`) calls `detach()` **first**, so our autocmds don't fire again, then `pcall(split:unmount())`.
  - When the panel closes from outside (buffer-local `BufWipeout`/`BufDelete`/`BufUnload` or `WinClosed` on the panel's winid), `on_external_close` calls `detach()` and then a scheduled force-wipe of the buffer (`:bd` only unloads it). It **never closes windows**: after `:bd` in the last window, that window now holds another buffer. nui's own `QuitPre`/`WinClosed` handlers stay in place and are harmless.
  - Async work: capture `panel.generation()` before starting and drop the result if it changed. `panel.handles()` → `bufnr, winid` when open.
- **Config:** `config.setup(opts)` deep-merges over the defaults, but list options (`list_paths`: `sections`, `spinner.frames`) are replaced whole, because `tbl_deep_extend` would merge them index by index. Each option has a rule in `rules`; failures and unknown keys are collected, reported in one `vim.notify` WARN, and reset to the default. The function returns the error list. It uses hand-written checks instead of `vim.validate` because that API changed between 0.10 and 0.11+. A new option needs: a default, a rule, and docs.
- **State:** section data, inspect cache and expand state live in a module-level table outside the split, so reopening re-renders instantly.
- **Async** (`cli.lua`): `cli.run(args, cb, { parse?, timeout? })` → `vim.SystemObj|nil`. `cb(result)` always runs once, on the main loop (`vim.schedule`). It never throws: every failure is `{ ok = false, err = <one line> }`.
  - `parse`: `"lines"` (default; `--format '{{json .}}'`, one object per line), `"json"` (whole stdout, e.g. `docker inspect` → array), `"raw"` (`result.stdout`). JSON `null` decodes to Lua `nil` (`luanil`), not `vim.NIL`.
  - Errors are made friendly: no `docker` on PATH, daemon down ("Docker daemon is not running", matching both the old "Cannot connect" message and the Docker 29+ "failed to connect to the docker API"), socket permission, otherwise the first stderr line with any `Error …:` prefix removed.
  - `opts.cmd` (default `{ "docker" }`) = executable + leading args. Missing executable → `{ missing = true, err = cli.missing_message(exe) }` (adds a WSL/Docker Desktop hint on WSL).
  - Timeout (`cli.timeout`, 30s): our own `vim.uv` timer sends SIGTERM. Don't use `vim.system`'s `timeout`, because the docker client traps SIGTERM and exits **143**, so code 124 never appears. Exit 130/143 or a signal means "docker was stopped".
  - Callers still check `panel.generation()` in `cb` before touching the UI.
  - In-flight jobs are tracked in `cli.lua`'s `running` set (added after `vim.system`, removed in the exit callback). `cli.kill_all()` SIGTERMs only those (finished ones, ok or error, are never touched; nothing is undone) and is called from a `VimLeavePre` autocmd (`DockerQuit` augroup in `plugin/docker.lua`, only if `docker.cli` is already loaded). `cli.running_count()` for tests.
  - `opts.on_output(line)` streams stdout/stderr line by line on the main loop (`M._stream_opts`; each stream keeps its own partial line, `\r` counts as a line break). The collected output is put back on `res.stdout`/`res.stderr`, so parsing and errors are unchanged; the last partial lines are flushed before `cb`.
- **Spinner** (`ui/spinner.lua`): `spinner.start(on_frame)` → `{ stop }`. **One shared `vim.uv` timer** drives all spinners: every active spinner gets the same frame on each tick (in sync). The timer starts with the first spinner, stops with the last, and a fresh animation starts at frame 1. Frames and interval come from `config.options.spinner` (default 80ms, `⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`). The first frame is delivered synchronously, and ticks run through `vim.schedule_wrap`. `stop()` is idempotent. A spinner whose `on_frame` errors is stopped. `stop_all()` (panel `detach()`) and `count()` cover them all.
  - Rendering: `tree.set_loading(id, true)` renders once immediately, then spinner frames call `tree.request_render()`, which coalesces to **one render per event-loop turn** however many spinners run (≈12/s with 4 loading, not ≈50).
- **Commands:**
  | Section | Command | Shows |
  | --- | --- | --- |
  | containers | `docker ps -a` | state icon, Names, grey (Status) |
  | images | `docker images` | in-use icon (`Containers` > 0), Repository:Tag, grey (Size) |
  | volumes | `docker volume ls` | Name, grey (Driver) |
  | networks | `docker network ls` | Name, grey (Driver) |
- **Container details** (`inspect.lua`): `inspect.fetch(id, cb)` → `cli.run({ "inspect", "--type", "container", id }, …, { parse = "json" })`. `inspect.parse(data)` → `{ ports, networks, volumes, env }`, and `inspect.groups` sets the display order and titles.
  - Ports: bindings from `NetworkSettings.Ports` (running) or `HostConfig.PortBindings` (stopped, when NetworkSettings.Ports is `{}`), plus `Config.ExposedPorts`. A host IP of `""`/`0.0.0.0`/`::` collapses to `8080 → 80/tcp` (Docker lists both v4 and v6); a specific IP gives `127.0.0.1:5432 → 5432/tcp`; exposed-only gives `9000/tcp (not published)`. Sorted numerically.
  - Networks: `name  ip`, or the name only when the IP is empty (stopped). Sorted.
  - Volumes: `source → dest (type, rw|ro)`. Named volumes use `Name`, not `/var/lib/docker/volumes/…`. Bind sources may be Windows paths under Docker Desktop.
  - Env: `Config.Env` as-is.
  - Image: `Config.Image` (nil when empty) → the first child of an expanded container, a `detail` node `<item id>:image` with `label = "Image:"` (hl `DockerGroup`), placed above the groups.

  - Tree: container items have `container = ID` and are expandable. Children come from `state.details[ID]` (`{ details }` or `{ err }`) and form 4 `group` nodes (`<item id>:<key>`, text = title, `detail` = count, hl `DockerGroup`) holding `detail` lines (`<group id>:<i>`) or `(none)`. **Every node under a container sets `section`, `container` and `owner` (the item's node id)** so `R` finds it.
  - `load_container(cid, node_id)` puts a spinner on the container line, tracks `state.detail_jobs[cid]` (one job per container), checks the generation, caches, `set_nodes`, then `restore_expanded(node_id)`.
  - `restore_expanded(parent_id)` re-expands every node in `state.expanded` under a parent (roots when nil) and returns expanded containers that lack details. It runs on `create`, after a section reload (`apply_children`) and after a container load, which is how group expand state survives refreshes and reopen.
  - `R` scope: if the node has `container`, clear that container's details and re-inspect it; otherwise reload the section. A Containers reload clears the whole `state.details`, and expanded containers are re-inspected automatically.
  - Counts: section headers get `detail = #items` (`▾ Containers (5)`) once loaded; groups get their line count.
- **Tree** (`ui/tree.lua`): one `NuiTree` per open panel (`state.tree`, dropped by `tree.reset()` from panel `detach()`). Expand state lives in `state.expanded[node.id]`, so it survives close/reopen and `:bd`.
  - Node ids: `section:<id>`. Header nodes get an empty children table `{}`, because nui's `node:expand()` is a no-op when children is nil.
  - `node.expandable` drives the ▸/▾ icon (custom `prepare_node`), independent of whether children exist yet.
  - Always pass the panel's `BUF_OPTIONS` into `NuiTree`; otherwise it sets `bufhidden=hide` and breaks the wipe-on-close cleanup.
  - Loading data: `state.data[section_id] = { items } | { err }` is a module-level cache that survives close/reopen. `tree.load_section(id)` shows the spinner, runs `cli.run(spec.args)` (tracked in `state.jobs[id]`, so there is at most one job per section), stores the result even if the panel closed, and calls `set_nodes(child_nodes(id), "section:" .. id)` only if `panel.generation()` is unchanged. Each load stores `loaded_at = vim.uv.now()`. **On open** (`tree.create`), when `load_on_open` is set (default true), every section that has no data or is older than `reuse_seconds` (default 10) loads; cached lists and counts stay visible until fresh ones arrive, and expand state is untouched. With `load_on_open = false`, only expanded sections that were never loaded load on open, and the rest load on first expand. Later expands use the cache. A failed section shows `(error)` on its header (`section_count`), so failures such as docker missing are visible while collapsed. `R` (`refresh_node`) reloads the section of the node under the cursor (header, item, error or `(none)` line), expands it if needed, and keeps the old children visible until the result arrives. `tree.clear_cache()` forgets everything.
  - Item rendering: spec fields `item_icon(item) → icon, hl` and `item_detail(item) → string|nil`. `prepare_node` draws: indent → ▸/▾ slot → icon → text → ` (detail)` (`DockerDetail`, grey) → spinner. Containers: `format_item` = Names only, `item_detail` = Status, `item_icon` by `State`: running (`DockerRunning`→DiagnosticOk), exited/dead (`DockerExited`→DiagnosticError), paused/restarting (`DockerPaused`→DiagnosticWarn), other (`DockerCreated`→Comment). Images: `item_icon` = running icon if `tonumber(Containers) > 0`, otherwise the other icon (`"N/A"` counts as unused); `item_detail` = Size.
  - **Icons live in config** (`config.defaults.icons`: `docker`, `help`, `collapsed`, `expanded`, `state.{running,exited,paused,other}`). They are read at render time (`tree.icons()`, `sections.state_icon(key)`), so `setup()` changes apply on the next open. `sections.lua` keeps only the state → (icon key, highlight) mapping (`STATE_KEYS`); highlights stay in code. An empty icon (`""`) is hidden with no trailing space. Non-expandable nodes are padded to the arrow's display width so text lines up. Rules: every icon path must be a string (generated in a loop in `config.lua`). Write glyphs with Python escapes and check the bytes, because the Write tool can drop them.
  - `node.label` (e.g. `Image:`) is drawn before the icon and text with `DockerGroup`.
  - Children: `kind` is `item` (`section:<id>:<ID|Name>`, de-duplicated with `#<index>` because images share an ID across tags), `empty` (`(none)`, hl `DockerEmpty`) or `error` (`result.err`, hl `DockerError`). **Every child sets `section`** so `R` works on it.
  - `tree.create` rebuilds children from the cache and auto-loads expanded sections that have no data (e.g. the panel closed mid-load). `tree.reset()` stops spinners and kills running jobs (`job:kill(15)`).
  - Loading: `tree.set_loading(node_id, bool)` / `tree.is_loading(node_id)`. `state.loading[id] = { spinner, frame }`; `prepare_node` appends ` <frame>` (hl `DockerSpinner`) after the node text. Each frame does a full `tree:render()`, which is cheap for a few lines and keeps the cursor. `tree.reset()` stops every loading spinner. Async callbacks must check `panel.generation()` before calling `set_loading`.
  - Title node: id `title`, kind `title`, the first root node. Its `prepare_node` returns **2 lines** (`  Docker` … right-aligned `󰘥 Help <?>`, then a blank line), and it is not expandable. Padding uses the panel's window width. The panel's `WinResized` autocmd calls `tree.render()` (a full re-render re-prepares the title). The cursor starts on line 3 (the first section).
  - Highlights (`tree.set_highlights()`, all `default = true`): text groups **link** (`DockerSection`/`DockerTitle` → Title, `DockerHelpHint`/`DockerEmpty`/`DockerDetail` → Comment, `DockerSpinner` → DiagnosticInfo, `DockerError` → DiagnosticError, `DockerGroup` → Label, `DockerHelpKey` → Special). **Icon groups** (`DockerIcon`, `DockerTitleIcon`, `DockerRunning`, `DockerExited`, `DockerPaused`, `DockerCreated`) use `color_of(source)`, which copies only fg/ctermfg (links resolved), so glyphs never inherit italic/bold from a colourscheme (e.g. an italic Comment). It falls back to a link when the source has no fg. A `ColorScheme` autocmd (`DockerHighlights` group, registered once) re-applies them and re-renders.
- **Actions** (`actions.lua`): the target is `tree.container_under_cursor()` → `{ id, name, state, node_id }` from the item line or any line under it (`container`/`owner`); elsewhere it warns. `run()` guards against a second action on the same container (`state.busy[id]`), puts a spinner on the container line, runs `cli.run({ verb, id }, …, { parse = "raw" })`, notifies success (INFO) or `result.err` (ERROR), then reloads `containers` (and `images` after rm) if the panel generation is unchanged. `s` on a `running` container only notifies "already running" (no console, no command). Remove asks via `vim.fn.confirm`; a running container gets a different prompt and `rm -f`.
  - Visual range: `s`/`x`/`r`/`d` have `modes = { "n", "x" }` in `KEYMAPS` (`docker.Keymap.modes`, default `{ "n" }`). `actions.targets()` reads `line("v")`/`line(".")`, leaves visual mode and calls `tree.containers_in_range(first, last)` (unique containers in panel order, detail lines count as their container). `run(target, args, opts)` takes `opts = { done, refresh, console?, label?, on_ok?, batch? }`; `run_all` gives several targets a shared batch: errors are reported one by one, successes in one INFO, and the sections reload once when the last run finishes (`load_section` skips while a reload is in flight). `d` asks one confirm for all. Tests: `tests/test_actions_visual.lua`.
  - Remove (`d`): `remove()` takes containers first (`remove_containers`), else images (`remove_images`), else warns; a mixed selection removes only the containers. Image targets come from `tree.image_under_cursor()` / `images_in_range()` → `{ id, name, node_id }`, `id` = `repo:tag` (tags can share an ID, and `docker rmi <ID>` refuses those) or the ID when a part is `<none>`. Runs `rmi <id>` through `run_all`, never `-f`; reloads images. `take_selection()` reads the visual range and leaves visual mode. Tests: `tests/test_actions_images.lua`.
  - Prune (`p`): `tree.section_under_cursor()` (any line of a section) → y/N confirm → `docker <container|image|volume|network> prune -f` (Docker defaults: dangling images, anonymous volumes) through the same `run()` with busy key `prune:<section>` and spinner on `section:<id>` (so `busy_nodes()`/`restore_busy()` cover it), console output, INFO with the reclaimed space; reloads the section (containers also reloads images). Via `run()` opts `label` (console/error text) and `on_ok(result)` (message).
  - Logs: a full-width bottom split (`botright <logs.height>new`, run from a normal window when there is one so it copies that window's options). `:new` gives the empty buffer a terminal job needs, and resets `winfixbuf`/`winfixwidth`/`winfixheight` copied from a plugin window. Started with `jobstart(cmd, { term = true })` on 0.11+ and `termopen` on 0.10. The buffer is `docker-logs://<name>` (ft `docker-logs`, bufhidden wipe), and a buffer-local `q` stops the job and wipes it. `l` again focuses the existing split. `actions._logs_cmd(id)` builds the command (a test hook). **Real-docker tests must use a throwaway container**, never the user's.
  - Shell (`T`): `actions.shell()` → `docker exec -it <id> sh` (`_shell_cmd(id)` test hook) on a running container only (otherwise WARN). Logs and shell share the local `open_terminal(opts)` (`kind` = `logs`/`shell` → ft `docker-<kind>`; buffers are found by **exact** name, because `bufnr()` matches partial names). `interactive` = insert mode, focus a live shell even in another tabpage, and close the split on exit, except when the shell could not start (exit 125–127, or an error within 1s), which keeps the error visible. `q` sends Ctrl-C + Ctrl-D (every `QUIT_RETRY_MS`) and stops the job only after `QUIT_GRACE_MS`, because killing the `docker exec` client leaves `sh` running in the container. Height: `shell.height` (15). Buffer `docker-shell://<name>`.
- **Keymaps:** `KEYMAPS` in `ui/panel.lua` (`{ keys, desc, fn, modes? }`) is the only place to add panel mappings. `set_keymaps` maps them, and `panel.keymaps()` feeds the `?` float, so the help is always in sync.
- **Help float** (`ui/help.lua`): a `nui.popup` anchored to the panel window (`relative = { type = "win" }`, centred), with a rounded border titled " Keymaps ". nui draws the border as a separate float, so the content window is relative to the border window. `q`/`<Esc>`/`?` close it and return focus to the panel. `BufLeave`/`WinLeave` close it without stealing focus. Panel `detach()` calls `help.close()`, and it does nothing when the panel is narrower than 20 columns.
- **Compose** (`compose/`): a separate panel, not a section of `:Docker` (whose panel/tree are singletons). It reuses `cli.run`, `spinner`, config (`width`/`position`/`icons`), `docker.ui.tree.set_highlights()`, `sections.state_icon(state)` and the help float (`help.toggle(panel_module)`; default is the docker panel).
  - **Command** (`compose/cmd.lua`): `resolve()` → `{ "docker", "compose" }` if `docker` exists and `docker compose version` succeeds (sync probe `_has_plugin`), else `{ "docker-compose" }`, else `nil, reason`. Only success is cached (`reset()`). All compose calls go through `cmd.run(args, cb, opts)` with args **after** the command (`{ "-f", file, … }`); unresolved → `{ ok = false, missing = true, err }`, and `:DockerCompose` shows that reason (not "not a valid compose file").
  - `:DockerCompose` checks the buffer **by content, not filename**: a saved, unmodified `.yml`/`.yaml` file, then `docker compose -f <abs> config --services` must succeed with ≥1 service; otherwise WARN and no panel. Open + (in panel / same file / non-YAML buffer) → close; another compose file → re-target (close + open).
  - Tree state (file, services, `ps` status, expanded, busy) lives in `compose/tree.lua`. Title node = 3 lines (title + help hint, file name, blank); `FIRST_LINE = 4`. Node ids `services`, `services:<name>`. Status from `compose ps -a --format json` (JSON lines or array; running replica wins); no container → `(not created)`. Load = `config --services` (+ `ps`), with a spinner on the header; `R` reloads both.
  - `s`: a service whose cached `ps` State is `running` (and not busy) only notifies "already running". Otherwise `compose -f <file> up -d <svc>` (`-d` or it never returns), `parse = "raw"`, `UP_TIMEOUT` 5 min, `busy[svc]` guard, spinner on the line, INFO/ERROR, then reload `ps` if the panel is open. `r`: `down <svc>` then `up -d <svc>` (`_down_args`), skipped if `down` fails/cancelled. Both go through `run_steps(action)` (one console task, `set_job` per step; `busy[svc].action`). Panel close kills load jobs, never `up`/restart. `compose/panel.lua` `detach()` stops only its own spinners (`tree.reset()`).
- **Console** (`ui/console.lua`): one shared bottom `nui.split` (`relative = "editor"`, `position = "bottom"`, `size = console.height`, `enter = false`, so focus stays). Buffer `docker-console://`, ft `docker-console`, `bufhidden=wipe`, not modifiable; `winfixbuf`/`winfixheight`; `q` closes. Same robust `is_open()` + external-close handling as the panel. History lives in module `state.lines` (`{ text, hl }`, capped at `MAX_LINES` 1000) and is re-rendered on open. `console.begin(title)` opens it when `console.enabled`, appends `── HH:MM:SS  $ <title>` (`DockerConsoleHeader`) and returns `{ write(line), finish(result) }`; `finish` appends `✓ done` (`DockerConsoleOk`) or `✗ <err> (exit N)` (`DockerError`). Used by `actions` start/restart (`run(..., console = true)`) and compose `up`, both passing `on_output = task.write` and then `task.set_job(job)`. Tasks with a job are tracked in `state.running` (once, even when `set_job` is called per step); `console.cancel()` / `<C-c>` in the console kills the newest (`job:kill(15)`), and `finish` then writes `✗ cancelled` (`DockerConsoleWarn`). `c` in both panels and `:DockerConsole` toggle it.
- **Running work survives reopen:** `actions` `state.busy[id] = node_id` (`busy_nodes()`); `ui/tree.lua` `restore_busy()` puts spinners back in `create()` and after a Containers reload. The action callback clears the spinner and reloads when the panel **is open now** (not same generation). Compose `state.busy[svc] = { file, task }`; `create()` restores spinners for the same file; `<C-c>` in the compose panel = `tree.cancel()`.
- **Logs split** is shared: `actions.open_logs(bufname, cmd, label)` (editor window = not floating and not ft `docker-panel`/`docker-compose-panel`/`docker-console`). `l` in :Docker → `docker-logs://<name>`; `l` in the compose panel → `compose/tree.logs()`: `<compose cmd> -f <file> logs -f --tail N <svc>` (`_logs_cmd(cmd, file, svc)` test hook), buffer `docker-logs://compose/<file name>/<svc>`.
- **Mappings (panel buffer):** `<CR>`/`o` toggle, `R` refresh, `s`/`x`/`r` start/stop/restart, `d` remove container/image (these four also in visual mode), `p` prune, `l` logs, `T` shell, `c` console, `?` help, `q` close.

## Build steps
- [x] 1. **Structure:** module skeletons, `:Docker` command, config defaults, health check, vimdoc, README
- [x] 2. **Config + setup:** `vim.tbl_deep_extend` merge + validation (lists replace instead of merging; invalid → warn once + default)
- [x] 3. **Panel:** nui Split open/close/toggle, `q`, buffer options, robust toggle after `:bd`/`:bw`/`:q`
- [x] 4. **Tree with headers:** 4 collapsed headers (`▸`/`▾`), `<CR>`/`o` toggles
- [x] 5. **Spinner:** animate the loading node; clean up on close
- [x] 6. **CLI runner:** `vim.system` + `vim.schedule`, JSON lines/json/raw parsing, friendly one-line errors, timeout
- [x] 7. **Wire up:** expand → spinner → run → children → render; errors as an error child node; cache on collapse; `R` refresh
- [x] 8. **Container details:** inspect → Ports / Networks / Volumes / Env collapsible groups
- [x] 9. **Polish:** load on open (`load_on_open`, `reuse_seconds`), shared spinner timer + coalesced renders; header + group counts, `:checkhealth` configuration section (`config.errors`), README features + preview (state icons + highlights were done early, in step 7)
- [x] 10. **Actions:** `s` start, `x` stop, `r` restart, `d` remove (confirm; `rm -f` when running), `l` logs split (`docker logs -f`), `logs` config
- [x] 11. **Compose:** `:DockerCompose` (validate the buffer's compose file), Docker-Compose panel, Services with state, `s` = `up -d`, `R`, `?`, `:checkhealth` compose check
- [x] 12. **Console:** bottom `docker-console` split streaming start/restart/`compose up` output (`cli.run` `on_output`), `console` config, `c` toggle
- [x] 13. **Shell:** `T` = `docker exec -it <id> sh` in a bottom terminal split, `shell.height` config
- [x] 14. **Remove images:** `d` on an image line (or a visual selection of images) = `docker rmi <repo:tag>` (confirm, never forced)

## Conventions
- Lua, **4-space indent**, 120 columns, double quotes (`.stylua.toml`).
- Every module is `local M = {} ... return M`, with LuaLS annotations (`---@param`, `---@class`).
- Lazy-require inside functions in `init.lua`/`plugin/` so startup stays cheap.
- Never touch buffers/windows from a `vim.system` callback without `vim.schedule`.
- **Keep docs in sync on every step:** when config defaults, mappings, commands or the API change, update `doc/docker.txt`, `README.md` and this file together.

## Verify
```sh
# headless test suite (finds nui.nvim via $NUI or lazy/vim.pack paths;
# docker tests are skipped when no daemon is reachable)
tests/run.sh
tests/run.sh config spinner     # only some tests (tests/test_<name>.lua)
tests/run.sh --actions          # also start/stop/rm a throwaway `docker-nvim-test` container and image tag
# loads without errors
nvim --headless -u NONE --cmd "set rtp+=." -c "lua require('docker')" -c "qa"
# help tags build (no duplicate tags)
nvim --headless -u NONE -c "helptags doc" -c "qa"
```
Interactive: add the repo to rtp along with nui.nvim, then `:Docker`, `:help docker`, `:checkhealth docker`.
Tests: `tests/test_*.lua` are plain Lua scripts run with `nvim --headless -u NONE` (repo + nui on rtp, `README.md` open). Each prints `PASS`/`FAIL` lines and a final `ALL PASS` / `N FAILED`. When you change behaviour, update or add a test file and run `tests/run.sh`.
- Tests that check the expand path pin `load_on_open = false` on their first line.
- Tests needing real docker are read-only, except `test_actions_docker.lua`. It only acts on the throwaway container that `run.sh --actions` creates from `nginx:alpine` and always removes, and on the `docker-nvim-test:rmi` tag it adds to that image. **Never run actions against the user's containers.**
- Tests must not assume a particular container is running; work out the expected icon or state from `docker inspect`.

Toggle checks (step 3+): `:Docker`×3 toggles; `:Docker` → `:bd` in the panel → `:Docker` reopens one panel; the same with `:q` and `:bw`.
