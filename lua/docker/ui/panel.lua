---Side panel lifecycle (nui.split).
---
---Open state is always derived from live window/buffer validity, never stored as a
---boolean. Closing the panel from outside (:bd, :bw, :q, <C-w>c, ...) wipes the
---buffer (bufhidden=wipe) or unloads it, and the DockerPanel autocmds drop our
---references, so the next :Docker always mounts a fresh split.

local M = {}

local AUGROUP = "DockerPanel"

---Panel buffer options. Also passed to NuiTree, which would otherwise apply its
---own defaults (bufhidden=hide) and break the wipe-on-close cleanup.
local BUF_OPTIONS = {
    buftype = "nofile",
    bufhidden = "wipe",
    buflisted = false,
    swapfile = false,
    modifiable = false,
    readonly = true,
    filetype = "docker-panel",
}

local state = {
    ---@type NuiSplit|nil
    split = nil,
    ---Bumped on every close; async work started under an older generation must
    ---drop its result (see M.generation()).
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

---Current panel generation. Capture it before starting async work and compare
---when the result arrives; a mismatch means the panel was closed meanwhile.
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

---Drop our references and stop panel work. Idempotent and safe to call from
---autocmds while the buffer is being deleted.
---@return NuiSplit|nil split The split that was attached, if any
local function detach()
    vim.api.nvim_create_augroup(AUGROUP, { clear = true })
    require("docker.ui.help").close()
    require("docker.ui.spinner").stop_all()
    require("docker.ui.tree").reset()
    state.gen = state.gen + 1
    local split = state.split
    state.split = nil
    return split
end

---The panel was closed from outside (:bd, :bw, :q, <C-w>c, :e in the panel...).
---Never close windows here: after `:bd` in the last window, the panel's window
---now shows another buffer and must stay.
---@param bufnr integer
local function on_external_close(bufnr)
    if not detach() then
        return
    end
    -- `:bd` only unloads a buffer; wipe it so no stale "docker-panel" buffer lingers.
    vim.schedule(function()
        if vim.api.nvim_buf_is_valid(bufnr) then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
    end)
end

---@param split NuiSplit
local function attach(split)
    state.split = split
    local bufnr = split.bufnr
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
        pattern = tostring(split.winid),
        callback = function()
            on_external_close(bufnr)
        end,
    })
    -- Re-render on resize so the title's right-aligned help hint follows the width.
    local winid = split.winid
    vim.api.nvim_create_autocmd("WinResized", {
        group = group,
        callback = function()
            if vim.tbl_contains(vim.v.event.windows or {}, winid) then
                require("docker.ui.tree").render()
            end
        end,
    })
end

---@class docker.Keymap
---@field keys string[] Keys
---@field desc string Shown in the `?` help float
---@field fn fun()
---@field modes? string[] Modes to map (default { "n" }; "x" = visual selection)

---Panel keymaps: the single source for both the mappings and the `?` help float.
---@type docker.Keymap[]
local KEYMAPS = {
    {
        keys = { "<CR>", "o" },
        desc = "Expand / collapse",
        fn = function()
            require("docker.ui.tree").toggle_node()
        end,
    },
    {
        keys = { "R" },
        desc = "Refresh section",
        fn = function()
            require("docker.ui.tree").refresh_node()
        end,
    },
    {
        keys = { "s" },
        desc = "Start container(s) (visual: selection)",
        modes = { "n", "x" },
        fn = function()
            require("docker.actions").start()
        end,
    },
    {
        keys = { "x" },
        desc = "Stop container(s) (visual: selection)",
        modes = { "n", "x" },
        fn = function()
            require("docker.actions").stop()
        end,
    },
    {
        keys = { "r" },
        desc = "Restart container(s) (visual: selection)",
        modes = { "n", "x" },
        fn = function()
            require("docker.actions").restart()
        end,
    },
    {
        keys = { "d" },
        desc = "Remove container(s) / image(s) (visual: selection)",
        modes = { "n", "x" },
        fn = function()
            require("docker.actions").remove()
        end,
    },
    {
        keys = { "p" },
        desc = "Prune section (asks first)",
        fn = function()
            require("docker.actions").prune()
        end,
    },
    {
        keys = { "l" },
        desc = "Container logs",
        fn = function()
            require("docker.actions").logs()
        end,
    },
    {
        keys = { "T" },
        desc = "Shell in container (sh)",
        fn = function()
            require("docker.actions").shell()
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
            require("docker.ui.help").toggle()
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

---@param split NuiSplit
local function set_keymaps(split)
    local opts = { noremap = true, nowait = true }
    for _, km in ipairs(KEYMAPS) do
        for _, mode in ipairs(km.modes or { "n" }) do
            split:map(mode, km.keys, km.fn, opts)
        end
    end
end

---Mount a fresh split. No-op if the panel is already open.
function M.open()
    if M.is_open() then
        return
    end
    detach() -- clear leftovers from a panel that died without our autocmds firing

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
    set_keymaps(split)
    require("docker.ui.tree").create(split.bufnr, BUF_OPTIONS)
    -- Start on the first section (line 1 is the title, line 2 is blank).
    local last = vim.api.nvim_buf_line_count(split.bufnr)
    vim.api.nvim_win_set_cursor(split.winid, { math.min(3, last), 0 })
end

---Close the panel. No-op if it is already closed.
function M.close()
    local split = detach()
    if split then
        pcall(split.unmount, split)
    end
end

function M.toggle()
    if M.is_open() then
        M.close()
    else
        M.open()
    end
end

return M
