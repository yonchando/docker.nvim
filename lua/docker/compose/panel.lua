---Compose panel lifecycle (nui.split). Same robust-toggle rules as docker.ui.panel:
---open state is derived from live window/buffer validity, and closing from outside
---(:bd, :bw, :q, <C-w>c, ...) drops our references so the next open mounts fresh.

local M = {}

local AUGROUP = "DockerComposePanel"

---Also passed to NuiTree, which would otherwise set bufhidden=hide.
local BUF_OPTIONS = {
    buftype = "nofile",
    bufhidden = "wipe",
    buflisted = false,
    swapfile = false,
    modifiable = false,
    readonly = true,
    filetype = "docker-compose-panel",
}

local state = {
    ---@type NuiSplit|nil
    split = nil,
    ---Bumped on every close; async results from an older generation are dropped.
    gen = 0,
}

---@return boolean
function M.is_open()
    local split = state.split
    return split ~= nil
        and split.winid ~= nil
        and vim.api.nvim_win_is_valid(split.winid)
        and split.bufnr ~= nil
        and vim.api.nvim_buf_is_valid(split.bufnr)
        and vim.api.nvim_win_get_buf(split.winid) == split.bufnr
end

---@return integer
function M.generation()
    return state.gen
end

---@return integer|nil bufnr, integer|nil winid
function M.handles()
    if not M.is_open() then
        return nil, nil
    end
    return state.split.bufnr, state.split.winid
end

---Drop our references and stop panel work. Idempotent.
---@return NuiSplit|nil split
local function detach()
    vim.api.nvim_create_augroup(AUGROUP, { clear = true })
    local help = require("docker.ui.help")
    if help.is_open() then
        help.close()
    end
    require("docker.compose.tree").reset() -- stops only the compose panel's spinners
    state.gen = state.gen + 1
    local split = state.split
    state.split = nil
    return split
end

---Closed from outside. Never closes windows (after `:bd` in the last window that
---window now shows another buffer); just wipes the unloaded buffer.
---@param bufnr integer
local function on_external_close(bufnr)
    if not detach() then
        return
    end
    vim.schedule(function()
        if vim.api.nvim_buf_is_valid(bufnr) then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
    end)
end

---@param split NuiSplit
local function attach(split)
    state.split = split
    local bufnr, winid = split.bufnr, split.winid
    local group = vim.api.nvim_create_augroup(AUGROUP, { clear = true })
    vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete", "BufUnload" }, {
        group = group,
        buffer = bufnr,
        callback = function()
            on_external_close(bufnr)
        end,
    })
    vim.api.nvim_create_autocmd("WinClosed", {
        group = group,
        pattern = tostring(winid),
        callback = function()
            on_external_close(bufnr)
        end,
    })
    vim.api.nvim_create_autocmd("WinResized", {
        group = group,
        callback = function()
            if vim.tbl_contains(vim.v.event.windows or {}, winid) then
                require("docker.compose.tree").render()
            end
        end,
    })
end

---Compose panel keymaps: the single source for the mappings and the `?` float.
---@type docker.Keymap[]
local KEYMAPS = {
    {
        keys = { "<CR>", "o" },
        desc = "Expand / collapse",
        fn = function()
            require("docker.compose.tree").toggle_node()
        end,
    },
    {
        keys = { "R" },
        desc = "Refresh services",
        fn = function()
            require("docker.compose.tree").refresh()
        end,
    },
    {
        keys = { "s" },
        desc = "Up service (docker compose up -d)",
        fn = function()
            require("docker.compose.tree").up()
        end,
    },
    {
        keys = { "r" },
        desc = "Restart service (compose down, then up -d)",
        fn = function()
            require("docker.compose.tree").restart()
        end,
    },
    {
        keys = { "l" },
        desc = "Service logs (docker compose logs -f)",
        fn = function()
            require("docker.compose.tree").logs()
        end,
    },
    {
        keys = { "<C-c>" },
        desc = "Cancel the service's running up / restart",
        fn = function()
            require("docker.compose.tree").cancel()
        end,
    },
    {
        keys = { "c" },
        desc = "Toggle output console",
        fn = function()
            require("docker.ui.console").toggle()
        end,
    },
    {
        keys = { "?" },
        desc = "Show this help",
        fn = function()
            require("docker.ui.help").toggle(M)
        end,
    },
    {
        keys = { "q" },
        desc = "Close panel",
        fn = function()
            M.close()
        end,
    },
}

---@return docker.Keymap[]
function M.keymaps()
    return KEYMAPS
end

---Mount a fresh split showing the compose tree. No-op if already open.
function M.open()
    if M.is_open() then
        return
    end
    detach()

    local ok, Split = pcall(require, "nui.split")
    if not ok then
        vim.notify("docker.nvim: nui.nvim is required (MunifTanjim/nui.nvim)", vim.log.levels.ERROR)
        return
    end

    local opts = require("docker.config").options
    local split = Split({
        relative = "editor",
        position = opts.position,
        size = opts.width,
        enter = true,
        buf_options = BUF_OPTIONS,
        win_options = {
            number = false,
            relativenumber = false,
            signcolumn = "no",
            foldcolumn = "0",
            wrap = false,
            spell = false,
            list = false,
            cursorline = true,
            winfixwidth = true,
            winfixbuf = true,
        },
    })

    split:mount()
    attach(split)
    local map_opts = { noremap = true, nowait = true }
    for _, km in ipairs(KEYMAPS) do
        split:map("n", km.keys, km.fn, map_opts)
    end
    local tree = require("docker.compose.tree")
    tree.create(split.bufnr, BUF_OPTIONS)
    local last = vim.api.nvim_buf_line_count(split.bufnr)
    vim.api.nvim_win_set_cursor(split.winid, { math.min(tree.FIRST_LINE, last), 0 })
end

---Close the panel. No-op if it is already closed.
function M.close()
    local split = detach()
    if split then
        pcall(split.unmount, split)
    end
end

return M
