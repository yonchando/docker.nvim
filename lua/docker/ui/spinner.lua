---Spinners driven by one shared timer. Every active spinner gets the same frame on
---each tick (they animate in sync), and the timer only runs while a spinner is
---active. Frames and interval come from config.options.spinner.

local M = {}

---@class docker.Spinner
---@field stop fun() Stop the spinner; idempotent

---Active spinners and their frame callbacks.
---@type table<docker.Spinner, fun(frame: string)>
local active = {}

---@type uv.uv_timer_t|nil
local timer = nil
local index = 0

local function stop_timer()
    if timer then
        timer:stop()
        if not timer:is_closing() then
            timer:close()
        end
        timer = nil
    end
end

---Call `on_frame`; a spinner whose callback errors is stopped instead of
---repeating the error every tick.
---@param spinner docker.Spinner
---@param on_frame fun(frame: string)
---@param frame string
local function call(spinner, on_frame, frame)
    local ok, err = pcall(on_frame, frame)
    if not ok then
        spinner.stop()
        vim.notify("docker.nvim: spinner stopped: " .. tostring(err), vim.log.levels.DEBUG)
    end
end

local function tick()
    local frames = require("docker.config").options.spinner.frames
    index = index % #frames + 1
    local frame = frames[index]
    for spinner, on_frame in pairs(active) do
        call(spinner, on_frame, frame)
    end
end

local function ensure_timer()
    if timer then
        return
    end
    local interval = require("docker.config").options.spinner.interval
    timer = assert(vim.uv.new_timer())
    timer:start(interval, interval, vim.schedule_wrap(tick))
end

---Start a spinner. Its first frame is shown immediately (the current shared frame);
---later frames run on the main loop, so `on_frame` may touch buffers and windows.
---@param on_frame fun(frame: string)
---@return docker.Spinner
function M.start(on_frame)
    local frames = require("docker.config").options.spinner.frames
    if next(active) == nil then
        index = 1 -- a fresh animation starts at the first frame
    end

    ---@type docker.Spinner
    local spinner = {}
    function spinner.stop()
        if active[spinner] then
            active[spinner] = nil
            if next(active) == nil then
                stop_timer()
            end
        end
    end

    active[spinner] = on_frame
    call(spinner, on_frame, frames[index] or frames[1])
    if active[spinner] then
        ensure_timer()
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
