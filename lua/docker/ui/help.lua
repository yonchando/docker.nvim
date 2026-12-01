---Keymap help float (`?` in the panel), positioned over the panel window.
---Content comes from panel.keymaps(), so it always matches the real mappings.

local M = {}

local MIN_PANEL_WIDTH = 20

---@type NuiPopup|nil
local popup = nil

local function set_highlights()
    vim.api.nvim_set_hl(0, "DockerHelpKey", { link = "Special", default = true })
end

---@return boolean
function M.is_open()
    return popup ~= nil and popup.winid ~= nil and vim.api.nvim_win_is_valid(popup.winid)
end

---Close the float. Idempotent; safe to call from autocmds and panel detach().
---@param focus_panel? boolean Move the cursor back to the panel (closing from inside the float)
function M.close(focus_panel)
    local p = popup
    popup = nil -- clear first: unmount fires BufLeave, which would call close() again
    if not p then
        return
    end
    local was_in_float = vim.api.nvim_get_current_win() == p.winid
    pcall(p.unmount, p)
    local _, panel_win = require("docker.ui.panel").handles()
    if focus_panel and was_in_float and panel_win then
        pcall(vim.api.nvim_set_current_win, panel_win)
    end
end

---@return NuiLine[] lines, integer width Display width of the widest line
local function build_lines()
    local Line = require("nui.line")
    local keymaps = require("docker.ui.panel").keymaps()

    local key_col = 0
    for _, km in ipairs(keymaps) do
        key_col = math.max(key_col, vim.fn.strdisplaywidth(table.concat(km.keys, " / ")))
    end

    local lines, width = {}, 0
    for _, km in ipairs(keymaps) do
        local keys = table.concat(km.keys, " / ")
        local line = Line()
        line:append(" ")
        line:append(keys, "DockerHelpKey")
        line:append(string.rep(" ", key_col - vim.fn.strdisplaywidth(keys) + 2))
        line:append(km.desc)
        line:append(" ")
        width = math.max(width, line:width())
        table.insert(lines, line)
    end
    return lines, width
end

---Open the float over the panel. No-op if the panel is closed or too narrow.
function M.open()
    if M.is_open() then
        return
    end
    local _, panel_win = require("docker.ui.panel").handles()
    if not panel_win then
        return
    end
    local panel_width = vim.api.nvim_win_get_width(panel_win)
    if panel_width < MIN_PANEL_WIDTH then
        return
    end

    set_highlights()
    local lines, content_width = build_lines()
    local Popup = require("nui.popup")
    local p = Popup({
        relative = { type = "win", winid = panel_win },
        position = "50%",
        size = {
            width = math.min(content_width, panel_width - 4),
            height = #lines,
        },
        enter = true,
        focusable = true,
        zindex = 50,
        border = {
            style = "rounded",
            text = { top = " Keymaps ", top_align = "center" },
        },
        buf_options = {
            modifiable = false,
            readonly = true,
            bufhidden = "wipe",
            swapfile = false,
            filetype = "docker-help",
        },
        win_options = {
            cursorline = false,
            wrap = false,
            winhighlight = "Normal:NormalFloat,FloatBorder:FloatBorder",
        },
    })
    popup = p
    p:mount()

    vim.bo[p.bufnr].modifiable = true
    vim.bo[p.bufnr].readonly = false
    for i, line in ipairs(lines) do
        line:render(p.bufnr, -1, i)
    end
    vim.bo[p.bufnr].modifiable = false
    vim.bo[p.bufnr].readonly = true

    local opts = { noremap = true, nowait = true }
    for _, key in ipairs({ "q", "<Esc>", "?" }) do
        p:map("n", key, function()
            M.close(true)
        end, opts)
    end
    p:on({ "BufLeave", "WinLeave" }, function()
        vim.schedule(M.close)
    end, { once = true })
end

function M.toggle()
    if M.is_open() then
        M.close(true)
    else
        M.open()
    end
end

return M
