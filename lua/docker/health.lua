---:checkhealth docker

local M = {}

---@param list string[]
---@return string
local function join(list)
    return table.concat(list, ", ")
end

local function check_config()
    vim.health.start("docker.nvim: configuration")
    local config = require("docker.config")
    local o = config.options
    local summary = string.format(
        "width = %s, position = %s, sections = { %s }",
        vim.inspect(o.width),
        o.position,
        join(o.sections)
    )
    if #config.errors == 0 then
        vim.health.ok(summary)
    else
        for _, err in ipairs(config.errors) do
            vim.health.warn(err, { "Fix it in your setup() call; the default is used meanwhile" })
        end
        vim.health.info("Active: " .. summary)
    end
    vim.health.info("Icons need a Nerd Font (https://www.nerdfonts.com); this cannot be detected")
end

function M.check()
    vim.health.start("docker.nvim")

    if vim.fn.has("nvim-0.10") == 1 then
        vim.health.ok("Neovim >= 0.10")
    else
        vim.health.error("Neovim >= 0.10 is required")
    end

    if pcall(require, "nui.split") and pcall(require, "nui.tree") then
        vim.health.ok("nui.nvim found")
    else
        vim.health.error("nui.nvim not found", { "Install MunifTanjim/nui.nvim" })
    end

    if vim.fn.executable("docker") ~= 1 then
        vim.health.error("`docker` executable not found on PATH")
    else
        local res = vim.system({ "docker", "version", "--format", "{{.Server.Version}}" }, { text = true }):wait(5000)
        if res.code == 0 then
            vim.health.ok("Docker daemon reachable (server " .. vim.trim(res.stdout or "") .. ")")
        else
            vim.health.warn("`docker` found but the daemon is not reachable", {
                vim.trim(res.stderr or ""),
                "Start the Docker daemon or check permissions (docker group)",
            })
        end
        local compose = vim.system({ "docker", "compose", "version", "--short" }, { text = true }):wait(5000)
        if compose.code == 0 then
            vim.health.ok("Docker Compose " .. vim.trim(compose.stdout or "") .. " (:DockerCompose)")
        else
            vim.health.warn("`docker compose` not available; :DockerCompose will not work", {
                "Install the Docker Compose v2 plugin (docker-compose-plugin)",
            })
        end
    end

    check_config()
end

return M
