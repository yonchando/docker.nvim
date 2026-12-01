---Configuration defaults and merging.

local M = {}

---@class docker.SpinnerConfig
---@field frames string[] Animation frames shown while a docker command runs
---@field interval integer Milliseconds between frames

---@class docker.Config
---@field width integer Panel width in columns
---@field position "right"|"left" Panel side
---@field spinner docker.SpinnerConfig
---@field sections string[] Section ids, in display order

---@type docker.Config
M.defaults = {
    width = 40,
    position = "right",
    spinner = {
        frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
        interval = 80,
    },
    sections = { "containers", "images", "volumes", "networks" },
}

---Active options. Starts as a copy of the defaults so `:Docker` works without `setup()`.
---@type docker.Config
M.options = vim.deepcopy(M.defaults)

---Merge user options over the defaults.
---TODO(step 2): validate option types and section ids.
---@param opts? docker.Config
function M.setup(opts)
    M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

return M
