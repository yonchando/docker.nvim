---Timer-based spinner. Each spinner calls `on_frame(frame)` every interval until stopped.

local M = {}

---@class docker.Spinner
---@field stop fun()

---Start a spinner.
---TODO(step 5): vim.uv timer cycling config.options.spinner.frames, calling
---on_frame via vim.schedule; track active spinners so stop_all() can clean up.
---@param on_frame fun(frame: string)
---@return docker.Spinner
function M.start(on_frame)
    local _ = on_frame
    return { stop = function() end }
end

---Stop every active spinner (used when the panel closes).
---TODO(step 5)
function M.stop_all()
end

return M
