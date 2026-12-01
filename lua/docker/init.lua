---@mod docker docker.nvim
---Public API. `:Docker` calls `toggle()`; `setup()` is optional.

local M = {}

---Configure the plugin. Optional: defaults are used when it is never called.
---@param opts? docker.Config
function M.setup(opts)
    require("docker.config").setup(opts)
end

---Open the panel (no-op if it is already open).
function M.open()
    require("docker.ui.panel").open()
end

---Close the panel (no-op if it is already closed).
function M.close()
    require("docker.ui.panel").close()
end

---Open the panel if closed, close it if open.
function M.toggle()
    require("docker.ui.panel").toggle()
end

return M
