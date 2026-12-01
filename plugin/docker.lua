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

vim.api.nvim_create_user_command("DockerCompose", function()
    require("docker.compose").toggle()
end, { desc = "Toggle the docker.nvim compose panel for the current compose file" })
