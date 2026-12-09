---Container actions for the panel: start / stop / restart / remove / logs.
---Every action works on the container under the cursor (its line or any line under it).

local M = {}

local state = {
    ---Containers with an action in flight, by ID → the container's node id; a
    ---second action on the same container is ignored until the first finishes.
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

---Run `docker <args>` for a container with a spinner on its line, report the
---result, then refresh the lists it affects.
---@param target docker.ContainerTarget
---@param args string[] e.g. { "stop", id }
---@param done_msg string e.g. "stopped"
---@param refresh string[] Section ids to reload afterwards (if loaded or containers)
---@param console? boolean Stream the output to the bottom console split
---@param label? string Command text for the console/errors (default `docker <verb> <name>`)
---@param on_ok? fun(result: docker.CliResult): string|nil Success message (default `<done_msg> <name>`)
local function run(target, args, done_msg, refresh, console, label, on_ok)
    if state.busy[target.id] then
        return
    end
    state.busy[target.id] = target.node_id
    local tree = require("docker.ui.tree")
    local panel = require("docker.ui.panel")
    tree.set_loading(target.node_id, true)
    label = label or ("docker " .. args[1] .. " " .. target.name)
    local task = console and require("docker.ui.console").begin(label) or nil
    require("docker.cli").run(args, function(result)
        state.busy[target.id] = nil
        if task then
            task.finish(result)
        end
        if result.ok then
            notify(on_ok and on_ok(result) or (done_msg .. " " .. target.name))
        else
            notify((label:gsub("^docker ", "")) .. " failed: " .. (result.err or "unknown error"), vim.log.levels.ERROR)
        end
        if not panel.is_open() then
            return -- panel closed: it reloads on the next open
        end
        -- The panel may have been reopened meanwhile (the spinner was restored).
        tree.set_loading(target.node_id, false)
        for _, section_id in ipairs(refresh) do
            tree.load_section(section_id)
        end
    end, { parse = "raw", on_output = task and task.write or nil })
end

---`docker start`; a container that is already running is left alone (INFO only).
function M.start()
    local t = M.target()
    if not t then
        return
    end
    if t.state == "running" then
        notify(t.name .. " is already running")
        return
    end
    run(t, { "start", t.id }, "started", { "containers" }, true)
end

function M.stop()
    local t = M.target()
    if t then
        run(t, { "stop", t.id }, "stopped", { "containers" })
    end
end

function M.restart()
    local t = M.target()
    if t then
        run(t, { "restart", t.id }, "restarted", { "containers" }, true)
    end
end

---Remove after a y/N confirmation. A running container is force-removed (`rm -f`),
---and the prompt says so.
function M.remove()
    local t = M.target()
    if not t then
        return
    end
    local running = t.state == "running"
    local prompt = running and string.format("Container %s is running. Stop and remove it?", t.name)
        or string.format("Remove container %s?", t.name)
    if vim.fn.confirm(prompt, "&Yes\n&No", 2) ~= 1 then
        return
    end
    local args = running and { "rm", "-f", t.id } or { "rm", t.id }
    -- Images: a removed container can leave its image unused.
    run(t, args, "removed", { "containers", "images" })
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
    run(target, { spec.kind, "prune", "-f" }, "pruned", spec.refresh, true, cmd, function(result)
        local msg = "pruned unused " .. section_id
        local reclaimed = (result.stdout or ""):match("Total reclaimed space:%s*([^\r\n]+)")
        return reclaimed and (msg .. " (reclaimed " .. reclaimed .. ")") or msg
    end)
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

---Plugin windows a logs split must not be opened from.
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

---Open (or focus) a bottom terminal split following `cmd` (a `logs -f` command).
---`q` in the split closes it, which stops the follow. Shared by the container
---(`l` in :Docker) and compose service (`l` in :DockerCompose) logs.
---@param bufname string e.g. "docker-logs://web"
---@param cmd string[]
---@param label string For messages, e.g. "web"
function M.open_logs(bufname, cmd, label)
    local existing = vim.fn.bufnr(bufname)
    if existing ~= -1 then
        local win = vim.fn.bufwinid(existing)
        if win ~= -1 then
            vim.api.nvim_set_current_win(win)
            return
        end
        pcall(vim.api.nvim_buf_delete, existing, { force = true })
    end

    if vim.fn.executable(cmd[1]) ~= 1 then
        notify(cmd[1] .. " executable not found on PATH", vim.log.levels.ERROR)
        return
    end

    local height = require("docker.config").options.logs.height
    -- Start from a normal window so :new copies its options, not the panel's.
    local base = editor_window()
    if base then
        vim.api.nvim_set_current_win(base)
    end
    -- Full editor width at the very bottom, under the editor windows and the panel.
    vim.cmd("botright " .. height .. "new")
    -- :new opens a fresh empty buffer (what a terminal job needs). Undo window
    -- options it may have copied from a plugin window.
    vim.wo.winfixbuf = false
    vim.wo.winfixwidth = false
    vim.wo.winfixheight = false
    vim.wo.cursorline = false
    local buf = vim.api.nvim_get_current_buf()

    local ok, job
    if vim.fn.has("nvim-0.11") == 1 then
        ok, job = pcall(vim.fn.jobstart, cmd, { term = true })
    else
        ok, job = pcall(vim.fn.termopen, cmd)
    end
    if not ok or job <= 0 then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
        notify("could not start logs for " .. label, vim.log.levels.ERROR)
        return
    end

    pcall(vim.api.nvim_buf_set_name, buf, bufname)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].buflisted = false
    vim.bo[buf].filetype = "docker-logs"
    vim.wo.number = false
    vim.wo.relativenumber = false
    vim.wo.signcolumn = "no"
    vim.wo.winfixheight = true
    vim.keymap.set("n", "q", function()
        pcall(vim.fn.jobstop, job)
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end, { buffer = buf, nowait = true, desc = "Close docker logs" })
    vim.cmd("normal! G") -- follow: terminal output scrolls while the cursor is on the last line
end

---Open (or focus) a bottom split following `docker logs -f` for the container.
function M.logs()
    local t = M.target()
    if t then
        M.open_logs(logs_bufname(t.name), M._logs_cmd(t.id), t.name)
    end
end

---@param id string
---@return boolean
function M.is_busy(id)
    return state.busy[id] ~= nil
end

---Node ids of containers with an action in flight.
---@return string[]
function M.busy_nodes()
    return vim.tbl_values(state.busy)
end

return M
