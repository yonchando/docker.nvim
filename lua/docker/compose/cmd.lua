---@mod docker.compose.cmd Which Docker Compose CLI to run
---Prefers the v2 plugin (`docker compose`) and falls back to the standalone
---`docker-compose` binary. A successful lookup is cached; a failed one is retried
---on the next call (the user may install docker while Neovim runs).

local M = {}

---@type string[]|nil
local cached

---Probe for `docker compose` (only run when the `docker` executable exists).
---@return boolean
local function has_plugin()
    local ok, res = pcall(function()
        return vim.system({ "docker", "compose", "version", "--short" }, { text = true }):wait(5000)
    end)
    return ok and res and res.code == 0
end

---The compose command prefix, e.g. `{ "docker", "compose" }` or `{ "docker-compose" }`.
---@return string[]|nil cmd
---@return string|nil reason One-line message when no compose CLI is found
function M.resolve()
    if cached then
        return cached
    end
    local docker = vim.fn.executable("docker") == 1
    if docker and M._has_plugin() then
        cached = { "docker", "compose" }
    elseif vim.fn.executable("docker-compose") == 1 then
        cached = { "docker-compose" }
    end
    if cached then
        return cached
    end
    local reason = docker and "Docker Compose not found (install the docker compose plugin or docker-compose)"
        or "docker and docker-compose not found on PATH"
    if vim.fn.has("wsl") == 1 then
        reason = reason .. " (on WSL, enable WSL integration in Docker Desktop)"
    end
    return nil, reason
end

---Display name of the resolved command, or nil.
---@return string|nil
function M.name()
    local cmd = M.resolve()
    return cmd and table.concat(cmd, " ") or nil
end

---Run `<compose cmd> <args>` through `docker.cli.run`. When no compose CLI exists,
---`cb` gets `{ ok = false, missing = true, err = reason }` (still async).
---@param args string[] e.g. { "-f", file, "config", "--services" }
---@param cb fun(result: docker.CliResult)
---@param opts? docker.CliOpts
---@return vim.SystemObj|nil
function M.run(args, cb, opts)
    local cmd, reason = M.resolve()
    if not cmd then
        vim.schedule(function()
            cb({ ok = false, items = {}, err = reason, missing = true })
        end)
        return nil
    end
    return require("docker.cli").run(args, cb, vim.tbl_extend("force", opts or {}, { cmd = cmd }))
end

---Forget the cached command (tests).
function M.reset()
    cached = nil
end

M._has_plugin = has_plugin

return M
