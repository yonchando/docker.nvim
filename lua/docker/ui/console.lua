---Bottom "docker-console" split (nui.split) that shows the output of long-running
---commands (`docker start`, `docker compose up`) as it arrives.
---
---The log lives in module state, so closing the split (q, :bd, :q, ...) loses
---nothing: the next command (or `c` in a panel) reopens it with the history.
---Open state is derived from live window/buffer validity, as in ui/panel.lua.

local M = {}

local AUGROUP = "DockerConsole"
local NS = vim.api.nvim_create_namespace("docker_console")

---Keep at most this many lines of history.
M.MAX_LINES = 1000

local BUF_OPTIONS = {
    buftype = "nofile",
    bufhidden = "wipe",
    buflisted = false,
    swapfile = false,
    modifiable = false,
    filetype = "docker-console",
}

---@class docker.ConsoleLine
---@field text string
---@field hl? string Highlight group for the whole line

local state = {
    ---@type NuiSplit|nil
    split = nil,
    ---@type docker.ConsoleLine[]
    lines = {},
    ---Tasks with a job that has not finished, oldest first.
    ---@type docker.ConsoleTask[]
    running = {},
}

---@return boolean
function M.is_open()
    local split = state.split
    return split ~= nil
        and split.winid ~= nil
        and vim.api.nvim_win_is_valid(split.winid)
        and split.bufnr ~= nil
        and vim.api.nvim_buf_is_valid(split.bufnr)
        and vim.api.nvim_win_get_buf(split.winid) == split.bufnr
end

---@return integer|nil bufnr, integer|nil winid
function M.handles()
    if not M.is_open() then
        return nil, nil
    end
    return state.split.bufnr, state.split.winid
end

---@return docker.ConsoleLine[]
function M.lines()
    return state.lines
end

---Drop our references. Idempotent.
---@return NuiSplit|nil
local function detach()
    vim.api.nvim_create_augroup(AUGROUP, { clear = true })
    local split = state.split
    state.split = nil
    return split
end

---@param bufnr integer
local function on_external_close(bufnr)
    if not detach() then
        return
    end
    vim.schedule(function()
        if vim.api.nvim_buf_is_valid(bufnr) then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
    end)
end

---Write `entries` to the buffer, replacing lines [first, -1) (0-based).
---@param bufnr integer
---@param first integer
---@param entries docker.ConsoleLine[]
local function put(bufnr, first, entries)
    local texts = {}
    for i, e in ipairs(entries) do
        texts[i] = e.text
    end
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, first, -1, false, texts)
    vim.bo[bufnr].modifiable = false
    for i, e in ipairs(entries) do
        if e.hl then
            vim.api.nvim_buf_set_extmark(bufnr, NS, first + i - 1, 0, { line_hl_group = e.hl })
        end
    end
end

---Move the console window to the last line.
local function scroll()
    local bufnr, winid = M.handles()
    if winid then
        pcall(vim.api.nvim_win_set_cursor, winid, { vim.api.nvim_buf_line_count(bufnr), 0 })
    end
end

---Render the whole history into the buffer.
local function render_all()
    local bufnr = M.handles()
    if not bufnr then
        return
    end
    vim.api.nvim_buf_clear_namespace(bufnr, NS, 0, -1)
    if #state.lines == 0 then
        put(bufnr, 0, { { text = "" } })
    else
        put(bufnr, 0, state.lines)
    end
    scroll()
end

---Open the split at the bottom without moving the cursor. No-op if open.
function M.open()
    if M.is_open() then
        return
    end
    detach()
    local ok, Split = pcall(require, "nui.split")
    if not ok then
        vim.notify("docker.nvim: nui.nvim is required (MunifTanjim/nui.nvim)", vim.log.levels.ERROR)
        return
    end
    require("docker.ui.tree").set_highlights()
    local split = Split({
        relative = "editor",
        position = "bottom",
        size = require("docker.config").options.console.height,
        enter = false,
        buf_options = BUF_OPTIONS,
        win_options = {
            number = false,
            relativenumber = false,
            signcolumn = "no",
            foldcolumn = "0",
            wrap = false,
            spell = false,
            list = false,
            winfixheight = true,
            winfixbuf = true,
        },
    })
    split:mount()
    state.split = split
    pcall(vim.api.nvim_buf_set_name, split.bufnr, "docker-console://")

    local bufnr = split.bufnr
    local group = vim.api.nvim_create_augroup(AUGROUP, { clear = true })
    vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete", "BufUnload" }, {
        group = group,
        buffer = bufnr,
        callback = function()
            on_external_close(bufnr)
        end,
    })
    vim.api.nvim_create_autocmd("WinClosed", {
        group = group,
        pattern = tostring(split.winid),
        callback = function()
            on_external_close(bufnr)
        end,
    })
    split:map("n", "q", function()
        M.close()
    end, { noremap = true, nowait = true })
    split:map("n", "<C-c>", function()
        M.cancel()
    end, { noremap = true, nowait = true })
    render_all()
end

---Close the split (history is kept). No-op if closed.
function M.close()
    local split = detach()
    if split then
        pcall(split.unmount, split)
    end
end

function M.toggle()
    if M.is_open() then
        M.close()
    else
        M.open()
    end
end

---Forget the history (and blank the buffer if open).
function M.clear()
    state.lines = {}
    render_all()
end

---Append lines to the history and, when open, to the buffer.
---@param entries docker.ConsoleLine[]
local function append(entries)
    local was_empty = #state.lines == 0
    vim.list_extend(state.lines, entries)
    local excess = #state.lines - M.MAX_LINES
    if excess > 0 then
        state.lines = vim.list_slice(state.lines, excess + 1)
        render_all()
        return
    end
    local bufnr = M.handles()
    if not bufnr then
        return
    end
    -- An empty buffer still has one blank line: overwrite it the first time.
    put(bufnr, was_empty and 0 or vim.api.nvim_buf_line_count(bufnr), entries)
    scroll()
end

---@class docker.ConsoleTask
---@field title string
---@field write fun(line: string) Append one output line
---@field finish fun(result: docker.CliResult) Append the final status line
---@field set_job fun(job: vim.SystemObj|nil) Attach the running job, so it can be cancelled
---@field cancel fun(): boolean Kill the job (SIGTERM); false when there is none
---@field cancelled boolean
---@field job? vim.SystemObj

---@param task docker.ConsoleTask
local function untrack(task)
    for i, t in ipairs(state.running) do
        if t == task then
            table.remove(state.running, i)
            return
        end
    end
end

---Cancel the newest running task (`<C-c>` in the console).
---@return boolean cancelled
function M.cancel()
    local task = state.running[#state.running]
    if not task then
        vim.notify("docker.nvim: nothing running", vim.log.levels.INFO)
        return false
    end
    return task.cancel()
end

---@return integer
function M.running_count()
    return #state.running
end

---Start a new command block: open the split (when `console.enabled`), append a
---header line, and return the task used to stream its output.
---@param title string e.g. "docker start web"
---@return docker.ConsoleTask
function M.begin(title)
    if require("docker.config").options.console.enabled then
        M.open()
    end
    local header = { text = string.format("── %s  $ %s", os.date("%H:%M:%S"), title), hl = "DockerConsoleHeader" }
    append(state.lines[1] and { { text = "" }, header } or { header })
    ---@type docker.ConsoleTask
    local task
    task = {
        title = title,
        cancelled = false,
        write = function(line)
            append({ { text = line } })
        end,
        set_job = function(job)
            task.job = job
            -- A multi-step task (compose restart = down, then up) attaches each step's job.
            if job and not vim.tbl_contains(state.running, task) then
                table.insert(state.running, task)
            end
        end,
        cancel = function()
            if not task.job or task.cancelled then
                return false
            end
            task.cancelled = true
            append({ { text = "^C cancelling " .. title, hl = "DockerConsoleWarn" } })
            pcall(task.job.kill, task.job, 15)
            return true
        end,
        finish = function(result)
            untrack(task)
            task.job = nil
            if task.cancelled then
                append({ { text = "✗ cancelled", hl = "DockerConsoleWarn" } })
            elseif result.ok then
                append({ { text = "✓ done", hl = "DockerConsoleOk" } })
            else
                local text = "✗ " .. (result.err or "failed")
                if result.code and result.code ~= 0 then
                    text = text .. string.format(" (exit %d)", result.code)
                end
                append({ { text = text, hl = "DockerError" } })
            end
        end,
    }
    return task
end

return M
