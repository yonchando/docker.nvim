---Container details: `docker inspect <id>` → Ports / Networks / Volumes / Env groups.

local M = {}

---@class docker.ContainerDetails
---@field ports string[]    e.g. "0.0.0.0:8080 → 80/tcp"
---@field networks string[] e.g. "bridge  172.17.0.2"
---@field volumes string[]  e.g. "/data → /var/lib/x (volume, rw)"
---@field env string[]      e.g. "PATH=/usr/bin"

---Fetch and parse details for one container. `cb` runs on the main loop.
---TODO(step 8): run `docker inspect` via docker.cli and parse each group.
---@param id string Container id or name
---@param cb fun(ok: boolean, details: docker.ContainerDetails|nil, err: string|nil)
function M.fetch(id, cb)
    local _ = id
    vim.schedule(function()
        cb(false, nil, "docker.inspect.fetch: not implemented yet")
    end)
end

---Parse one decoded `docker inspect` object.
---TODO(step 8)
---@param data table
---@return docker.ContainerDetails
function M.parse(data)
    local _ = data
    return { ports = {}, networks = {}, volumes = {}, env = {} }
end

return M
