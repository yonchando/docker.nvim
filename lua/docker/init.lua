---@mod docker docker.nvim
---Public API. `:Docker` calls `toggle()`; `setup()` is optional.

local M = {}

---Configure the plugin. Optional: defaults are used when it is never called.
---@param opts? docker.Config
function M.setup(opts)
    require("docker.config").setup(opts)
end

---True when the docker CLI is on PATH; otherwise warn once and return false.
---@return boolean
local function docker_available()
    if vim.fn.executable("docker") == 1 then
        return true
    end
    vim.notify("docker.nvim: " .. require("docker.cli").missing_message("docker"), vim.log.levels.WARN)
    return false
end

---Open the panel (no-op if it is already open). Warns and does nothing when the
---`docker` executable is not on PATH.
function M.open()
    local panel = require("docker.ui.panel")
    if panel.is_open() or not docker_available() then
        return
    end
    panel.open()
end

---Close the panel (no-op if it is already closed).
function M.close()
    require("docker.ui.panel").close()
end

---Open the panel if closed, close it if open (closing works without docker).
function M.toggle()
    local panel = require("docker.ui.panel")
    if panel.is_open() then
        panel.close()
    else
        M.open()
    end
end

return M
