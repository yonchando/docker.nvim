---:checkhealth docker

local M = {}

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
        return
    end

    local res = vim.system({ "docker", "version", "--format", "{{.Server.Version}}" }, { text = true }):wait(5000)
    if res.code == 0 then
        vim.health.ok("Docker daemon reachable (server " .. vim.trim(res.stdout or "") .. ")")
    else
        vim.health.warn("`docker` found but the daemon is not reachable", {
            vim.trim(res.stderr or ""),
            "Start the Docker daemon or check permissions (docker group)",
        })
    end
end

return M
