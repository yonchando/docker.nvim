-- docker.nvim entry point: defines the :Docker user command.
-- Everything else is lazy-loaded through require("docker").

if vim.g.loaded_docker_nvim then
    return
end
vim.g.loaded_docker_nvim = true

if vim.fn.has("nvim-0.10") ~= 1 then
    vim.notify("docker.nvim requires Neovim >= 0.10", vim.log.levels.ERROR)
    return
end

vim.api.nvim_create_user_command("Docker", function()
    require("docker").toggle()
end, { desc = "Toggle the docker.nvim panel" })

vim.api.nvim_create_user_command("DockerConsole", function()
    require("docker.ui.console").toggle()
end, { desc = "Toggle the docker.nvim output console (start / compose up output)" })

vim.api.nvim_create_user_command("DockerCompose", function()
    require("docker.compose").toggle()
end, { desc = "Toggle the docker.nvim compose panel for the current compose file" })

-- Quitting (:qa, :qa!) cancels docker commands still in progress (e.g. a long
-- `compose up`), which would otherwise outlive Neovim. Finished ones are not touched.
vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("DockerQuit", { clear = true }),
    callback = function()
        local cli = package.loaded["docker.cli"]
        if cli then
            cli.kill_all()
        end
    end,
})
