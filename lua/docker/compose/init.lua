---@mod docker.compose Docker Compose panel
---`:DockerCompose` calls `toggle()`. The current buffer must be a saved YAML file
---that `docker compose config` accepts and that defines at least one service; the
---filename does not matter (compose.yaml, docker-compose.dev.yml, ...).

local M = {}

local validating = false

---@param msg string
---@param level? integer
local function notify(msg, level)
    vim.notify("docker.nvim: " .. msg, level or vim.log.levels.WARN)
end

---The current buffer's file if it can be a compose file, or nil + why not.
---@param bufnr? integer
---@return string|nil file Absolute path
---@return string|nil reason
function M.buffer_file(bufnr)
    bufnr = bufnr or 0
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name == "" or vim.bo[bufnr].buftype ~= "" or not name:lower():match("%.ya?ml$") then
        return nil, "not a YAML file (open a compose file, e.g. compose.yaml)"
    end
    local file = vim.fn.fnamemodify(name, ":p")
    if vim.fn.filereadable(file) ~= 1 then
        return nil, "save the file first (docker reads it from disk)"
    end
    if vim.bo[bufnr].modified then
        return nil, "save the file first (docker reads it from disk)"
    end
    return file
end

---Validate `file` with `docker compose config --services`; open the panel for it
---when it has services, otherwise warn and leave the panel closed.
---@param file string Absolute path
function M.open(file)
    if validating then
        return
    end
    validating = true
    require("docker.compose.cmd").run({ "-f", file, "config", "--services" }, function(result)
        validating = false
        if result.missing then
            notify(result.err)
            return
        end
        if not result.ok then
            notify("not a valid compose file: " .. (result.err or "unknown error"))
            return
        end
        local tree = require("docker.compose.tree")
        local services = tree.parse_services(result.stdout)
        if #services == 0 then
            notify("no services in " .. vim.fn.fnamemodify(file, ":~:."))
            return
        end
        local panel = require("docker.compose.panel")
        if panel.is_open() then
            panel.close() -- re-target to the new file
        end
        tree.set_file(file, services)
        panel.open()
    end, { parse = "raw" })
end

---Close the compose panel (no-op if closed).
function M.close()
    require("docker.compose.panel").close()
end

---`:DockerCompose`: close the panel when it is open (from its own buffer, the
---same compose file or a non-YAML buffer); otherwise check the current buffer and
---open the panel for it. From another compose file it switches to that file.
function M.toggle()
    local panel = require("docker.compose.panel")
    local file, reason = M.buffer_file(0)
    if panel.is_open() then
        local bufnr = panel.handles()
        if not file or vim.api.nvim_get_current_buf() == bufnr or file == require("docker.compose.tree").file() then
            panel.close()
            return
        end
    end
    if not file then
        notify(reason or "not a compose file")
        return
    end
    M.open(file)
end

return M
