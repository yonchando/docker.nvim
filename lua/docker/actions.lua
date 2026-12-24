---Container actions for the panel: start / stop / restart / remove / logs / shell.
---Start/stop/restart/remove work on the container under the cursor (its line or any
---line under it), or on every container in a visual selection. Remove also works
---on images.

local M = {}

local state = {
    ---Containers (by ID) and images (by "repo:tag" or ID) with an action in flight
    ---→ their node id; a second action on the same one is ignored until the first
    ---finishes.
    ---Survives panel close/reopen, so the tree can show the spinner again.
    ---@type table<string, string>
    busy = {},
}

---@param msg string
---@param level? integer
local function notify(msg, level)
    vim.notify("docker.nvim: " .. msg, level or vim.log.levels.INFO)
end

---The container under the cursor, or nil (with a warning).
---@return docker.ContainerTarget|nil
function M.target()
    local target = require("docker.ui.tree").container_under_cursor()
    if not target then
        notify("no container under the cursor", vim.log.levels.WARN)
    end
    return target
end

---First and last line of the visual selection, leaving visual mode; nil in other modes.
---@return integer|nil first, integer|nil last
local function take_selection()
    if not vim.fn.mode():match("^[vV\22]") then
        return nil, nil
    end
    local first, last = vim.fn.line("v"), vim.fn.line(".")
    if first > last then
        first, last = last, first
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    return first, last
end

---Every container the key press is about: the visual selection (any of their
---lines; visual mode is left), else the one under the cursor. Warns when empty.
---@return docker.ContainerTarget[]
function M.targets()
    local first, last = take_selection()
    if not first or not last then
        local t = M.target()
        return t and { t } or {}
    end
    local targets = require("docker.ui.tree").containers_in_range(first, last)
    if #targets == 0 then
        notify("no container in the selection", vim.log.levels.WARN)
    end
    return targets
end

---@class docker.ActionBatch
---@field pending integer Runs not finished yet
---@field names string[] Containers or images that succeeded
---@field done string e.g. "started"
---@field refresh string[] Sections to reload once all runs finished

---@class docker.RunOpts
---@field done string e.g. "stopped"
---@field refresh string[] Section ids to reload afterwards
---@field console? boolean Stream the output to the bottom console split
---@field label? string Command text for the console/errors (default `docker <verb> <name>`)
---@field on_ok? fun(result: docker.CliResult): string|nil Success message (default `<done> <name>`)
---@field batch? docker.ActionBatch Shared by the runs of one key press: one message + one reload

---@param names string[]
---@return string
local function join(names)
    return table.concat(names, ", ")
end

---Reload sections if the panel is open (closed: it reloads on the next open).
---@param refresh string[]
local function reload(refresh)
    if not require("docker.ui.panel").is_open() then
        return
    end
    local tree = require("docker.ui.tree")
    for _, section_id in ipairs(refresh) do
        tree.load_section(section_id)
    end
end

---Run `docker <args>` for a container or image with a spinner on its line, report the
---result, then refresh the lists it affects. Returns false when the target
---already has an action in flight (nothing is run).
---@param target docker.ContainerTarget|docker.ImageTarget
---@param args string[] e.g. { "stop", id }
---@param opts docker.RunOpts
---@return boolean
local function run(target, args, opts)
    if state.busy[target.id] then
        return false
    end
    state.busy[target.id] = target.node_id
    local tree = require("docker.ui.tree")
    local panel = require("docker.ui.panel")
    tree.set_loading(target.node_id, true)
    local label = opts.label or ("docker " .. args[1] .. " " .. target.name)
    local task = opts.console and require("docker.ui.console").begin(label) or nil
    local batch = opts.batch
    require("docker.cli").run(args, function(result)
        state.busy[target.id] = nil
        if task then
            task.finish(result)
        end
        if result.ok then
            if batch then
                table.insert(batch.names, target.name)
            else
                notify(opts.on_ok and opts.on_ok(result) or (opts.done .. " " .. target.name))
            end
        else
            notify((label:gsub("^docker ", "")) .. " failed: " .. (result.err or "unknown error"), vim.log.levels.ERROR)
        end
        if panel.is_open() then
            -- The panel may have been reopened meanwhile (the spinner was restored).
            tree.set_loading(target.node_id, false)
        end
        if not batch then
            reload(opts.refresh)
            return
        end
        batch.pending = batch.pending - 1
        if batch.pending == 0 then
            if #batch.names > 0 then
                notify(batch.done .. " " .. join(batch.names))
            end
            reload(batch.refresh)
        end
    end, { parse = "raw", on_output = task and task.write or nil })
    return true
end

---Run one action on several containers or images: per-target spinners and errors, one
---success message and one reload when the last one finishes.
---@param targets docker.ContainerTarget[]|docker.ImageTarget[]
---@param args_of fun(t: docker.ContainerTarget|docker.ImageTarget): string[]
---@param opts docker.RunOpts
local function run_all(targets, args_of, opts)
    if #targets == 1 then
        run(targets[1], args_of(targets[1]), opts)
        return
    end
    local batch = { pending = 0, names = {}, done = opts.done, refresh = opts.refresh }
    opts = vim.tbl_extend("force", opts, { batch = batch })
    -- Count first: a run that finishes synchronously must not see pending = 0 early.
    local todo = vim.tbl_filter(function(t)
        return not state.busy[t.id]
    end, targets)
    batch.pending = #todo
    for _, t in ipairs(todo) do
        run(t, args_of(t), opts)
    end
end

---`docker start`; containers already running are left alone (INFO only).
function M.start()
    local targets = M.targets()
    if #targets == 0 then
        return
    end
    local running, todo = {}, {}
    for _, t in ipairs(targets) do
        table.insert(t.state == "running" and running or todo, t)
    end
    if #running > 0 then
        notify(join(vim.tbl_map(function(t)
            return t.name
        end, running)) .. (#running == 1 and " is" or " are") .. " already running")
    end
    if #todo > 0 then
        run_all(todo, function(t)
            return { "start", t.id }
        end, { done = "started", refresh = { "containers" }, console = true })
    end
end

function M.stop()
    run_all(M.targets(), function(t)
        return { "stop", t.id }
    end, { done = "stopped", refresh = { "containers" } })
end

function M.restart()
    run_all(M.targets(), function(t)
        return { "restart", t.id }
    end, { done = "restarted", refresh = { "containers" }, console = true })
end

---Remove containers after one y/N confirmation. Running containers are
---force-removed (`rm -f`), and the prompt says so.
---@param targets docker.ContainerTarget[]
local function remove_containers(targets)
    local running = vim.tbl_filter(function(t)
        return t.state == "running"
    end, targets)
    local prompt
    if #targets == 1 then
        local t = targets[1]
        prompt = #running == 1 and string.format("Container %s is running. Stop and remove it?", t.name)
            or string.format("Remove container %s?", t.name)
    else
        local names = join(vim.tbl_map(function(t)
            return t.name
        end, targets))
        prompt = string.format("Remove %d containers (%s)?", #targets, names)
        if #running > 0 then
            prompt = prompt .. string.format(" %d running will be stopped (rm -f).", #running)
        end
    end
    if vim.fn.confirm(prompt, "&Yes\n&No", 2) ~= 1 then
        return
    end
    -- Images: a removed container can leave its image unused.
    run_all(targets, function(t)
        return t.state == "running" and { "rm", "-f", t.id } or { "rm", t.id }
    end, { done = "removed", refresh = { "containers", "images" } })
end

---Remove images after one y/N confirmation. Never forced: docker refuses an image
---that a container uses, and its error is shown.
---@param targets docker.ImageTarget[]
local function remove_images(targets)
    local names = join(vim.tbl_map(function(t)
        return t.name
    end, targets))
    local prompt = #targets == 1 and string.format("Remove image %s?", names)
        or string.format("Remove %d images (%s)?", #targets, names)
    if vim.fn.confirm(prompt, "&Yes\n&No", 2) ~= 1 then
        return
    end
    run_all(targets, function(t)
        return { "rmi", t.id }
    end, { done = "removed", refresh = { "images" } })
end

---Remove the container or image under the cursor, or those in the visual
---selection. A selection with both removes only the containers.
function M.remove()
    local tree = require("docker.ui.tree")
    local first, last = take_selection()
    local containers, images
    if first and last then
        containers, images = tree.containers_in_range(first, last), tree.images_in_range(first, last)
    else
        containers, images = { tree.container_under_cursor() }, { tree.image_under_cursor() }
    end
    if #containers > 0 then
        remove_containers(containers)
    elseif #images > 0 then
        remove_images(images)
    else
        notify("no container or image " .. (first and "in the selection" or "under the cursor"), vim.log.levels.WARN)
    end
end

---Section id → `docker <kind> prune` kind, and the sections to reload afterwards.
---Docker defaults only: images = dangling, volumes = anonymous unused.
local PRUNE = {
    containers = { kind = "container", refresh = { "containers", "images" } },
    images = { kind = "image", refresh = { "images" } },
    volumes = { kind = "volume", refresh = { "volumes" } },
    networks = { kind = "network", refresh = { "networks" } },
}

---Prune the resource type of the section under the cursor (any line in it),
---after a y/N confirmation. Output streams to the console.
function M.prune()
    local section_id = require("docker.ui.tree").section_under_cursor()
    local spec = section_id and PRUNE[section_id]
    if not spec then
        notify("no section under the cursor", vim.log.levels.WARN)
        return
    end
    local busy_id = "prune:" .. section_id
    if state.busy[busy_id] then
        return
    end
    local cmd = "docker " .. spec.kind .. " prune"
    if vim.fn.confirm(string.format("Remove all unused %s (%s)?", section_id, cmd), "&Yes\n&No", 2) ~= 1 then
        return
    end
    local target = { id = busy_id, name = section_id, node_id = "section:" .. section_id }
    run(target, { spec.kind, "prune", "-f" }, {
        done = "pruned",
        refresh = spec.refresh,
        console = true,
        label = cmd,
        on_ok = function(result)
            local msg = "pruned unused " .. section_id
            local reclaimed = (result.stdout or ""):match("Total reclaimed space:%s*([^\r\n]+)")
            return reclaimed and (msg .. " (reclaimed " .. reclaimed .. ")") or msg
        end,
    })
end

---Command for the logs terminal. A test hook can replace it.
---@param id string
---@return string[]
function M._logs_cmd(id)
    local tail = require("docker.config").options.logs.tail
    return { "docker", "logs", "-f", "--tail", tostring(tail), id }
end

---@param name string
---@return string
local function logs_bufname(name)
    return "docker-logs://" .. name
end

---Plugin windows a terminal split must not be opened from.
local PLUGIN_FILETYPES = {
    ["docker-panel"] = true,
    ["docker-compose-panel"] = true,
    ["docker-console"] = true,
}

---A normal window to split from: not a plugin panel/console, not floating.
---@return integer|nil
local function editor_window()
    local candidates = { vim.fn.win_getid(vim.fn.winnr("#")) }
    vim.list_extend(candidates, vim.api.nvim_tabpage_list_wins(0))
    for _, win in ipairs(candidates) do
        if
            win ~= 0
            and vim.api.nvim_win_is_valid(win)
            and vim.api.nvim_win_get_config(win).relative == ""
            and not PLUGIN_FILETYPES[vim.bo[vim.api.nvim_win_get_buf(win)].filetype]
        then
            return win
        end
    end
    return nil
end

---Buffer with exactly this name (`bufnr()` also accepts partial matches, so
---"web" could find the buffer of "web-1").
---@param name string
---@return integer|nil
local function find_buffer(name)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_get_name(buf) == name then
            return buf
        end
    end
    return nil
end

---@param job integer|nil
---@return boolean
local function job_running(job)
    return job ~= nil and vim.fn.jobwait({ job }, 0)[1] == -1
end

---An interactive command that exits this soon with an error never got going.
local FAILED_START_MS = 1000

---How long `q` waits for a shell to exit by itself before stopping its job.
local QUIT_GRACE_MS = 500
local QUIT_RETRY_MS = 100

---@class docker.TerminalOpts
---@field bufname string e.g. "docker-logs://web"
---@field cmd string[]
---@field label string For messages, e.g. "web"
---@field kind "logs"|"shell" Filetype suffix (`docker-<kind>`) and message text
---@field height integer Split height in lines
---@field interactive? boolean Start in insert mode; close the split when the command exits

---Open (or focus) a full-width bottom terminal split running `opts.cmd`.
---`q` in the split stops the command and closes it.
---@param opts docker.TerminalOpts
local function open_terminal(opts)
    local cmd = opts.cmd
    local existing = find_buffer(opts.bufname)
    if existing then
        local win = vim.fn.bufwinid(existing)
        if opts.interactive then
            -- A live shell in another tabpage must not be killed: jump to it.
            -- A dead one (kept open to show its error) is replaced.
            win = job_running(vim.b[existing].terminal_job_id) and vim.fn.win_findbuf(existing)[1] or -1
        end
        if win ~= -1 then
            vim.api.nvim_set_current_win(win)
            if opts.interactive then
                vim.cmd("startinsert")
            end
            return
        end
        pcall(vim.api.nvim_buf_delete, existing, { force = true })
    end

    if vim.fn.executable(cmd[1]) ~= 1 then
        notify(cmd[1] .. " executable not found on PATH", vim.log.levels.ERROR)
        return
    end

    -- Start from a normal window so :new copies its options, not the panel's.
    local base = editor_window()
    if base then
        vim.api.nvim_set_current_win(base)
    end
    -- Full editor width at the very bottom, under the editor windows and the panel.
    vim.cmd("botright " .. opts.height .. "new")
    -- :new opens a fresh empty buffer (what a terminal job needs). Undo window
    -- options it may have copied from a plugin window.
    vim.wo.winfixbuf = false
    vim.wo.winfixwidth = false
    vim.wo.winfixheight = false
    vim.wo.cursorline = false
    local buf = vim.api.nvim_get_current_buf()

    local closing = false
    local function wipe()
        if vim.api.nvim_buf_is_valid(buf) then
            pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
    end

    local job_opts = vim.empty_dict()
    if opts.interactive then
        local started = vim.uv.now()
        job_opts.on_exit = function(_, code)
            -- A shell exits with the status of its last command, so an error code
            -- alone is normal. Stay open only when the shell could not start.
            local failed = code ~= 0 and ((code >= 125 and code <= 127) or vim.uv.now() - started < FAILED_START_MS)
            if closing or not failed then
                vim.schedule(wipe)
            end
        end
    end

    local ok, job
    if vim.fn.has("nvim-0.11") == 1 then
        job_opts.term = true
        ok, job = pcall(vim.fn.jobstart, cmd, job_opts)
    else
        ok, job = pcall(vim.fn.termopen, cmd, job_opts)
    end
    if not ok or job <= 0 then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
        notify("could not start " .. opts.kind .. " for " .. opts.label, vim.log.levels.ERROR)
        return
    end

    pcall(vim.api.nvim_buf_set_name, buf, opts.bufname)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].buflisted = false
    vim.bo[buf].filetype = "docker-" .. opts.kind
    vim.wo.number = false
    vim.wo.relativenumber = false
    vim.wo.signcolumn = "no"
    vim.wo.winfixheight = true
    vim.keymap.set("n", "q", function()
        if opts.interactive and not closing and job_running(job) then
            -- Killing the `docker exec` client leaves the shell running in the
            -- container, so ask it to exit first: Ctrl-C (drop the current line or
            -- command), then Ctrl-D. Repeated for nested shells and for a shell that
            -- is still starting. on_exit wipes the buffer.
            closing = true
            local deadline = vim.uv.now() + QUIT_GRACE_MS
            local function ask()
                if not job_running(job) then
                    return
                end
                if vim.uv.now() >= deadline then
                    pcall(vim.fn.jobstop, job)
                    wipe()
                    return
                end
                pcall(vim.fn.chansend, job, "\3\4")
                vim.defer_fn(ask, QUIT_RETRY_MS)
            end
            ask()
            return
        end
        pcall(vim.fn.jobstop, job)
        wipe()
    end, { buffer = buf, nowait = true, desc = "Close docker " .. opts.kind })
    if opts.interactive then
        vim.cmd("startinsert")
    else
        vim.cmd("normal! G") -- follow: terminal output scrolls while the cursor is on the last line
    end
end

---Open (or focus) a bottom split following `cmd` (a `logs -f` command). Shared by
---the container (`l` in :Docker) and compose service (`l` in :DockerCompose) logs.
---@param bufname string e.g. "docker-logs://web"
---@param cmd string[]
---@param label string For messages, e.g. "web"
function M.open_logs(bufname, cmd, label)
    open_terminal({
        bufname = bufname,
        cmd = cmd,
        label = label,
        kind = "logs",
        height = require("docker.config").options.logs.height,
    })
end

---Open (or focus) a bottom split following `docker logs -f` for the container.
function M.logs()
    local t = M.target()
    if t then
        M.open_logs(logs_bufname(t.name), M._logs_cmd(t.id), t.name)
    end
end

---Command for the shell terminal. A test hook can replace it.
---@param id string
---@return string[]
function M._shell_cmd(id)
    return { "docker", "exec", "-it", id, "sh" }
end

---Open (or focus) a bottom split with `sh` in the container (running ones only).
function M.shell()
    local t = M.target()
    if not t then
        return
    end
    if t.state ~= "running" then
        local why = t.state == "paused" and " is paused" or " is not running (press s to start it)"
        notify(t.name .. why, vim.log.levels.WARN)
        return
    end
    open_terminal({
        bufname = "docker-shell://" .. t.name,
        cmd = M._shell_cmd(t.id),
        label = t.name,
        kind = "shell",
        height = require("docker.config").options.shell.height,
        interactive = true,
    })
end

---@param id string
---@return boolean
function M.is_busy(id)
    return state.busy[id] ~= nil
end

---Node ids of containers, images and sections with an action in flight.
---@return string[]
function M.busy_nodes()
    return vim.tbl_values(state.busy)
end

return M
