---Compose panel tree (nui.tree): title → "Services" header → one line per service.
---
---Services come from `docker compose -f <file> config --services` (which also
---validates the file); each service's state comes from `docker compose ps -a`.
---Data and expand state live in module-level `state`, outside the split.

local M = {}

---Buffer line of the Services header (title, file name and a blank line above it).
M.FIRST_LINE = 4

local HEADER_ID = "services"

---@class docker.ComposeStatus
---@field State? string "running", "exited", ...
---@field Status? string e.g. "Up 2 minutes"

local state = {
    ---Absolute path of the compose file the panel shows.
    ---@type string|nil
    file = nil,
    ---Service names, or nil before the first load.
    ---@type string[]|nil
    services = nil,
    ---@type string|nil
    err = nil,
    ---State per service name, from `docker compose ps -a`.
    ---@type table<string, docker.ComposeStatus>
    status = {},
    ---@type string|nil
    status_err = nil,
    expanded = true,
    ---@type NuiTree|nil
    tree = nil,
    ---@type table<string, { spinner: docker.Spinner, frame: string }>
    loading = {},
    ---Running load jobs (config/ps); killed when the panel closes.
    ---@type vim.SystemObj[]
    jobs = {},
    ---Services with a running `up`, so a second `s` waits for the first. Kept
    ---across panel close/reopen (the spinner is restored) until `up` finishes.
    ---@type table<string, { file: string, task: docker.ConsoleTask, action: string }>
    busy = {},
}

---@param icon string|nil
---@return string
local function with_space(icon)
    return (icon and icon ~= "") and (icon .. " ") or ""
end

---@return docker.IconsConfig
local function icons()
    return require("docker.config").options.icons
end

---Service names from `config --services` stdout (one per line).
---@param stdout string|nil
---@return string[]
function M.parse_services(stdout)
    local services = {}
    for _, line in ipairs(vim.split(stdout or "", "\n", { plain = true })) do
        line = vim.trim(line)
        if line ~= "" then
            table.insert(services, line)
        end
    end
    return services
end

---Service → state from `ps -a --format json` stdout. Compose prints one JSON object
---per line (v2.21+) or one JSON array (older); nothing when no container exists.
---@param stdout string|nil
---@return table<string, docker.ComposeStatus>
function M.parse_ps(stdout)
    local text = vim.trim(stdout or "")
    local objects = {}
    local function decode(s)
        local ok, value = pcall(vim.json.decode, s, { luanil = { object = true, array = true } })
        return ok and value or nil
    end
    if text:sub(1, 1) == "[" then
        objects = decode(text) or {}
    else
        for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
            local obj = line ~= "" and decode(line)
            if type(obj) == "table" then
                table.insert(objects, obj)
            end
        end
    end
    local status = {}
    for _, obj in ipairs(objects) do
        -- With replicas a service has several containers; a running one wins.
        local name = obj.Service
        if name and (not status[name] or obj.State == "running") then
            status[name] = { State = obj.State, Status = obj.Status }
        end
    end
    return status
end

---Point the panel at `file` with already-validated services (from `:DockerCompose`).
---@param file string Absolute path
---@param services string[]
function M.set_file(file, services)
    if state.file ~= file then
        state.status = {}
        state.status_err = nil
        state.expanded = true
    end
    state.file = file
    state.services = services
    state.err = nil
end

---@return string|nil
function M.file()
    return state.file
end

---@return integer
local function panel_width()
    local _, winid = require("docker.compose.panel").handles()
    if winid then
        return vim.api.nvim_win_get_width(winid)
    end
    local width = require("docker.config").options.width
    return type(width) == "number" and width or 40
end

---"  Docker-Compose ... 󰘥 Help <?>", the file name, a blank line.
---@return NuiLine[]
local function prepare_title()
    local Line = require("nui.line")
    local left_icon, left_text = with_space(icons().docker), "Docker-Compose"
    local hint = with_space(icons().help) .. "Help <?>"
    local used = vim.fn.strdisplaywidth(left_icon .. left_text) + vim.fn.strdisplaywidth(hint)
    local title = Line()
    title:append(left_icon, "DockerTitleIcon")
    title:append(left_text, "DockerTitle")
    title:append(string.rep(" ", math.max(1, panel_width() - used)))
    title:append(hint, "DockerHelpHint")
    local file = Line()
    file:append(vim.fn.fnamemodify(state.file or "", ":~:."), "DockerDetail")
    return { title, file, Line() }
end

local TEXT_HL = {
    section = "DockerSection",
    empty = "DockerEmpty",
    error = "DockerError",
}

---@param node table
---@return NuiLine|NuiLine[]
local function prepare_node(node)
    if node.kind == "title" then
        return prepare_title()
    end
    local Line = require("nui.line")
    local line = Line()
    line:append(string.rep("  ", node:get_depth() - 1))
    local ic = icons()
    local slot = math.max(vim.fn.strdisplaywidth(with_space(ic.collapsed)), vim.fn.strdisplaywidth(with_space(ic.expanded)))
    local arrow = node.expandable and with_space(node:is_expanded() and ic.expanded or ic.collapsed) or ""
    line:append(arrow, "DockerIcon")
    line:append(string.rep(" ", slot - vim.fn.strdisplaywidth(arrow)))
    if node.icon and node.icon ~= "" then
        line:append(node.icon .. " ", node.icon_hl)
    end
    line:append(node.text, TEXT_HL[node.kind])
    if node.detail then
        line:append(" (" .. node.detail .. ")", "DockerDetail")
    end
    local loading = state.loading[node.id]
    if loading then
        line:append(" " .. loading.frame, "DockerSpinner")
    end
    return line
end

---@return NuiTree.Node[]
local function service_nodes()
    local Tree = require("nui.tree")
    if state.err then
        return { Tree.Node({ id = HEADER_ID .. ":error", kind = "error", text = state.err, expandable = false }) }
    end
    if not state.services then
        return {}
    end
    local nodes = {}
    local sections = require("docker.sections")
    for _, name in ipairs(state.services) do
        local st = state.status[name]
        local icon, hl = sections.state_icon(st and st.State)
        local detail = st and st.Status or "not created"
        if st and (detail == nil or detail == "") then
            detail = st.State
        end
        table.insert(nodes, Tree.Node({
            id = HEADER_ID .. ":" .. name,
            kind = "item",
            text = name,
            service = name,
            icon = icon,
            icon_hl = hl,
            detail = detail,
            expandable = false,
        }))
    end
    if #nodes == 0 then
        table.insert(nodes, Tree.Node({ id = HEADER_ID .. ":empty", kind = "empty", text = "(none)", expandable = false }))
    end
    if state.status_err then
        table.insert(nodes, Tree.Node({
            id = HEADER_ID .. ":status-error",
            kind = "error",
            text = "status: " .. state.status_err,
            expandable = false,
        }))
    end
    return nodes
end

---@return string|nil
local function header_detail()
    if state.err then
        return "error"
    end
    return state.services and tostring(#state.services) or nil
end

---@return NuiTree.Node[]
local function root_nodes()
    local Tree = require("nui.tree")
    local header = Tree.Node({
        id = HEADER_ID,
        kind = "section",
        text = "Services",
        detail = header_detail(),
        expandable = true,
    }, service_nodes())
    return { Tree.Node({ id = "title", kind = "title", text = "", expandable = false }), header }
end

---Rebuild the service lines from the cached data.
local function apply()
    if not state.tree then
        return
    end
    local header = state.tree:get_node(HEADER_ID)
    if not header then
        return
    end
    header.detail = header_detail()
    state.tree:set_nodes(service_nodes(), HEADER_ID)
    if state.expanded then
        header:expand()
    end
end

function M.render()
    if state.tree and vim.api.nvim_buf_is_valid(state.tree.bufnr) then
        state.tree:render()
    end
end

local render_pending = false

---Coalesce spinner redraws into one render per event-loop turn.
function M.request_render()
    if render_pending then
        return
    end
    render_pending = true
    vim.schedule(function()
        render_pending = false
        M.render()
    end)
end

---@param node_id string
---@param loading boolean
function M.set_loading(node_id, loading)
    local entry = state.loading[node_id]
    if loading then
        if entry or not state.tree then
            return
        end
        entry = { frame = "" }
        state.loading[node_id] = entry
        entry.spinner = require("docker.ui.spinner").start(function(frame)
            entry.frame = frame
            M.request_render()
        end)
        M.render()
    elseif entry then
        entry.spinner.stop()
        state.loading[node_id] = nil
        M.render()
    end
end

---@param node_id string
---@return boolean
function M.is_loading(node_id)
    return state.loading[node_id] ~= nil
end

---Load service states (`ps`), and with `with_services` also the service list
---(`config --services`), with a spinner on the header. No-op while loading.
---@param with_services? boolean
function M.load(with_services)
    if #state.jobs > 0 or not state.tree or not state.file then
        return
    end
    local compose = require("docker.compose.cmd")
    local panel = require("docker.compose.panel")
    local gen = panel.generation()
    local file = state.file
    local pending = 0

    local function done()
        pending = pending - 1
        if pending > 0 or panel.generation() ~= gen then
            return
        end
        state.jobs = {}
        apply()
        M.set_loading(HEADER_ID, false) -- re-renders
    end

    M.set_loading(HEADER_ID, true)
    local function start(args, cb)
        pending = pending + 1
        local job = compose.run(vim.list_extend({ "-f", file }, args), function(result)
            if panel.generation() == gen and state.file == file then
                cb(result)
            end
            done()
        end, { parse = "raw" })
        if job then
            table.insert(state.jobs, job)
        end
    end

    if with_services then
        start({ "config", "--services" }, function(result)
            if result.ok then
                state.services = M.parse_services(result.stdout)
                state.err = nil
            else
                state.err = result.err
            end
        end)
    end
    start({ "ps", "-a", "--format", "json" }, function(result)
        if result.ok then
            state.status = M.parse_ps(result.stdout)
            state.status_err = nil
        else
            state.status = {}
            state.status_err = result.err
        end
    end)
end

---Build the tree for a panel buffer, render the cached services and load their state.
---@param bufnr integer
---@param buf_options table<string, any>
---@return NuiTree
function M.create(bufnr, buf_options)
    require("docker.ui.tree").set_highlights()
    local Tree = require("nui.tree")
    local tree = Tree({
        bufnr = bufnr,
        buf_options = buf_options,
        nodes = root_nodes(),
        get_node_id = function(node)
            return node.id
        end,
        prepare_node = prepare_node,
    })
    state.tree = tree
    if state.expanded then
        tree:get_node(HEADER_ID):expand()
    end
    tree:render()
    -- An `up` started before the panel was closed is still running: show its spinner again.
    for service, busy in pairs(state.busy) do
        local node_id = HEADER_ID .. ":" .. service
        if busy.file == state.file and tree:get_node(node_id) then
            M.set_loading(node_id, true)
        end
    end
    M.load(state.services == nil)
    return tree
end

---Drop the tree (panel closed): stop our spinners and kill load jobs. A running
---`up` keeps going; it notifies when done.
function M.reset()
    for _, entry in pairs(state.loading) do
        entry.spinner.stop()
    end
    state.loading = {}
    for _, job in ipairs(state.jobs) do
        pcall(job.kill, job, 15)
    end
    state.jobs = {}
    state.tree = nil
end

---@return table|nil
local function node_under_cursor()
    return state.tree and state.tree:get_node() or nil
end

---Expand/collapse the Services header.
function M.toggle_node()
    local node = node_under_cursor()
    if not node or not node.expandable then
        return
    end
    if node:is_expanded() then
        node:collapse()
        state.expanded = false
    else
        node:expand()
        state.expanded = true
    end
    M.render()
end

---Reload the service list and states (`R`).
function M.refresh()
    if not state.tree then
        return
    end
    local header = state.tree:get_node(HEADER_ID)
    if header and not header:is_expanded() then
        header:expand()
        state.expanded = true
        M.render()
    end
    M.load(true)
end

---Service name under the cursor, or nil.
---@return string|nil
function M.service_under_cursor()
    local node = node_under_cursor()
    return node and node.service or nil
end

---Arguments (after the compose command) for `up` of one service (a test hook).
---@param file string
---@param service string
---@return string[]
function M._up_args(file, service)
    return { "-f", file, "up", "-d", service }
end

---Arguments (after the compose command) for `down` of one service (a test hook).
---@param file string
---@param service string
---@return string[]
function M._down_args(file, service)
    return { "-f", file, "down", service }
end

---Timeout for each `up`/`down` step: `up` may pull or build images first.
M.UP_TIMEOUT = 300000

---@class docker.ComposeAction
---@field name string "up" or "restart" (busy marker, cancel message)
---@field title string Console header, e.g. "compose up -d web"
---@field ok_msg string Info on success
---@field steps string[][] Compose args per step, run in order; a failing step stops the rest

---Run `action` on the service under the cursor: one console task for all steps,
---a spinner on the service line, and a `busy` guard that survives panel reopen.
---@param action fun(file: string, service: string): docker.ComposeAction
local function run_steps(action)
    local service = M.service_under_cursor()
    local file = state.file
    if not service or not file then
        vim.notify("docker.nvim: no service under the cursor", vim.log.levels.WARN)
        return
    end
    local current = state.busy[service]
    if current then
        local doing = current.action == "restart" and "restarting" or "starting"
        vim.notify("docker.nvim: " .. service .. " is already " .. doing, vim.log.levels.WARN)
        return
    end
    local spec = action(file, service)
    local node_id = HEADER_ID .. ":" .. service
    local task = require("docker.ui.console").begin(spec.title)
    local busy = { file = file, task = task, action = spec.name }
    state.busy[service] = busy
    M.set_loading(node_id, true)
    local compose = require("docker.compose.cmd")

    local function finish(result)
        if state.busy[service] == busy then
            state.busy[service] = nil
        end
        task.finish(result)
        if task.cancelled then
            vim.notify("docker.nvim: " .. service .. ": " .. spec.name .. " cancelled", vim.log.levels.WARN)
        elseif result.ok then
            vim.notify("docker.nvim: " .. service .. " " .. spec.ok_msg, vim.log.levels.INFO)
        else
            vim.notify("docker.nvim: " .. service .. ": " .. (result.err or "failed"), vim.log.levels.ERROR)
        end
        if state.tree then -- panel open (possibly reopened meanwhile): show the new state
            M.set_loading(node_id, false)
            M.load(false)
        end
    end

    local function step(i)
        local job = compose.run(spec.steps[i], function(result)
            if result.ok and not task.cancelled and i < #spec.steps then
                step(i + 1)
            else
                finish(result)
            end
        end, { parse = "raw", timeout = M.UP_TIMEOUT, on_output = task.write })
        task.set_job(job)
    end
    step(1)
end

---`docker compose up -d <service>` for the service under the cursor (`s`).
---Its output streams to the console split; `<C-c>` cancels it. A service that is
---already running (per the last `ps`) is left alone (INFO only).
function M.up()
    local service = M.service_under_cursor()
    local st = service and state.status[service]
    if st and st.State == "running" and not state.busy[service] then
        vim.notify("docker.nvim: " .. service .. " is already running", vim.log.levels.INFO)
        return
    end
    run_steps(function(file, service)
        return {
            name = "up",
            title = "compose up -d " .. service,
            ok_msg = "is up",
            steps = { M._up_args(file, service) },
        }
    end)
end

---`docker compose down <service>`, then `up -d <service>` (`r`): recreate the
---service. `up` is skipped when `down` fails or is cancelled.
function M.restart()
    run_steps(function(file, service)
        return {
            name = "restart",
            title = "compose down " .. service .. " && up -d " .. service,
            ok_msg = "restarted",
            steps = { M._down_args(file, service), M._up_args(file, service) },
        }
    end)
end

---Command for a service's logs terminal (a test hook can replace it).
---@param cmd string[] Resolved compose command, e.g. { "docker", "compose" }
---@param file string
---@param service string
---@return string[]
function M._logs_cmd(cmd, file, service)
    local tail = require("docker.config").options.logs.tail
    return vim.list_extend(vim.deepcopy(cmd), { "-f", file, "logs", "-f", "--tail", tostring(tail), service })
end

---Open (or focus) a bottom split following `compose logs -f` for the service
---under the cursor (`l`). `q` in the split closes it.
function M.logs()
    local service = M.service_under_cursor()
    local file = state.file
    if not service or not file then
        vim.notify("docker.nvim: no service under the cursor", vim.log.levels.WARN)
        return
    end
    local cmd, reason = require("docker.compose.cmd").resolve()
    if not cmd then
        vim.notify("docker.nvim: " .. (reason or "no docker compose command found"), vim.log.levels.ERROR)
        return
    end
    local bufname = string.format("docker-logs://compose/%s/%s", vim.fn.fnamemodify(file, ":t"), service)
    require("docker.actions").open_logs(bufname, M._logs_cmd(cmd, file, service), service)
end

---Cancel the running `up`/restart of the service under the cursor (`<C-c>`).
function M.cancel()
    local service = M.service_under_cursor()
    if not service then
        vim.notify("docker.nvim: no service under the cursor", vim.log.levels.WARN)
        return
    end
    local busy = state.busy[service]
    if not busy or busy.file ~= state.file or not busy.task.cancel() then
        vim.notify("docker.nvim: nothing running for " .. service, vim.log.levels.WARN)
    end
end

---@return boolean
function M.is_busy(service)
    return state.busy[service] ~= nil
end

return M
