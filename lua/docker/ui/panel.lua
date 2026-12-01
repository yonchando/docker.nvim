---Right-side panel lifecycle (nui.split).
---Open state is always derived from live window/buffer validity, so closing the
---panel from outside (:bd, :bw, :q, <C-w>c) never desyncs :Docker toggling.

local M = {}

---@type NuiSplit|nil
local split = nil

---@return boolean
function M.is_open()
    return split ~= nil
        and split.winid ~= nil
        and vim.api.nvim_win_is_valid(split.winid)
        and split.bufnr ~= nil
        and vim.api.nvim_buf_is_valid(split.bufnr)
end

---TODO(step 3): build a fresh NuiSplit, mount it, set buffer options, keymaps
---and the DockerPanel autocmds (BufWipeout/BufDelete/BufUnload/WinClosed → reset).
function M.open()
    if M.is_open() then
        return
    end
    vim.notify("docker.nvim: panel not implemented yet", vim.log.levels.INFO)
end

---TODO(step 3)
function M.close()
    if not M.is_open() then
        return
    end
    M.reset()
end

---Idempotent cleanup: stop spinners, drop the split. Safe on a dead buffer.
---TODO(step 3/5): stop spinner timers and cancel in-flight jobs.
function M.reset()
    if split then
        pcall(function()
            split:unmount()
        end)
    end
    split = nil
end

function M.toggle()
    if M.is_open() then
        M.close()
    else
        M.open()
    end
end

return M
