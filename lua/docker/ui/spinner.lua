---Timer-based spinner. Each spinner calls `on_frame(frame)` every interval until stopped.
---Frames and interval come from config.options.spinner.

local M = {}

---@class docker.Spinner
---@field stop fun() Stop the spinner; idempotent

---Active spinners, so the panel can stop them all when it closes.
---@type table<docker.Spinner, true>
local active = {}

---Start a spinner. The first frame is shown immediately; later frames run on the
---main loop (vim.schedule_wrap), so `on_frame` may touch buffers and windows.
---If `on_frame` errors, the spinner stops instead of repeating the error.
---@param on_frame fun(frame: string)
---@return docker.Spinner
function M.start(on_frame)
    local cfg = require("docker.config").options.spinner
    local frames, interval = cfg.frames, cfg.interval
    local timer = assert(vim.uv.new_timer())
    local index = 0
    local stopped = false

    ---@type docker.Spinner
    local spinner = {}

    function spinner.stop()
        if stopped then
            return
        end
        stopped = true
        active[spinner] = nil
        timer:stop()
        if not timer:is_closing() then
            timer:close()
        end
    end

    local function tick()
        if stopped then
            return
        end
        index = index % #frames + 1
        local ok, err = pcall(on_frame, frames[index])
        if not ok then
            spinner.stop()
            vim.notify("docker.nvim: spinner stopped: " .. tostring(err), vim.log.levels.DEBUG)
        end
    end

    active[spinner] = true
    tick()
    if not stopped then
        timer:start(interval, interval, vim.schedule_wrap(tick))
    end
    return spinner
end

---Number of running spinners.
---@return integer
function M.count()
    return vim.tbl_count(active)
end

---Stop every active spinner (used when the panel closes).
function M.stop_all()
    for spinner in pairs(active) do
        spinner.stop()
    end
end

return M
