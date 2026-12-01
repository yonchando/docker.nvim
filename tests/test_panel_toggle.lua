local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
require("docker").setup({ width = 40 })
local panel = require("docker.ui.panel")
local function panels()
    local wins, bufs = 0, 0
    for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "docker-panel" then wins = wins + 1 end
    end
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "docker-panel" then bufs = bufs + 1 end
    end
    return wins, bufs
end
local fails = 0
local function expect(name, open, wins)
    vim.wait(20) -- let scheduled cleanup run
    local w, b = panels()
    local ok = panel.is_open() == open and w == wins and b == wins
    if not ok then fails = fails + 1 end
    print(string.format("%s %-42s open=%s wins=%d bufs=%d totalwins=%d", ok and "PASS" or "FAIL", name, tostring(panel.is_open()), w, b, #vim.api.nvim_list_wins()))
end
local function in_panel(cmd)
    local _, win = panel.handles()
    vim.api.nvim_set_current_win(win)
    local ok, err = pcall(vim.cmd, cmd)
    if not ok then print("  (" .. cmd .. " error: " .. tostring(err) .. ")") end
end

vim.cmd("edit " .. vim.fn.fnameescape("README.md"))
vim.cmd("Docker"); expect(":Docker opens", true, 1)
local _, win = panel.handles()
print("  side=" .. (vim.api.nvim_win_get_position(win)[2] > 0 and "right" or "left") .. " width=" .. vim.api.nvim_win_get_width(win) .. " ft=" .. vim.bo.filetype .. " modifiable=" .. tostring(vim.bo.modifiable) .. " listed=" .. tostring(vim.bo.buflisted))
vim.cmd("Docker"); expect(":Docker closes", false, 0)
vim.cmd("Docker"); expect(":Docker reopens", true, 1)
vim.cmd("Docker"); vim.cmd("Docker"); vim.cmd("Docker"); expect("x3 toggles -> closed", false, 0)

for _, cmd in ipairs({ "bdelete", "bwipeout", "quit", "close", "bdelete!" }) do
    vim.cmd("Docker"); expect(":Docker before :" .. cmd, true, 1)
    in_panel(cmd); expect("after :" .. cmd .. " in panel", false, 0)
    vim.cmd("Docker"); expect(":Docker reopens after :" .. cmd, true, 1)
    vim.cmd("Docker"); expect(":Docker closes again", false, 0)
end

vim.cmd("Docker"); in_panel("bdelete"); vim.cmd("Docker"); vim.cmd("Docker"); vim.cmd("Docker")
expect("rapid :Docker x3 after :bd -> one panel", true, 1)

-- q mapping
local _, w2 = panel.handles(); vim.api.nvim_set_current_win(w2)
vim.api.nvim_feedkeys("q", "x", false); expect("q closes", false, 0)

-- :bd from outside the panel by buffer number
vim.cmd("Docker"); local b = panel.handles(); vim.cmd("wincmd p"); vim.cmd("bdelete " .. b)
expect(":bd <panelbuf> from another window", false, 0)

-- :e other file inside panel is blocked by winfixbuf
vim.cmd("Docker"); in_panel("edit LICENSE"); expect(":e in panel blocked, panel stays", true, 1)
vim.cmd("Docker")

-- panel as the only window: :bd keeps the window, panel state resets
vim.cmd("only"); vim.cmd("Docker"); vim.cmd("only"); expect(":only from panel", true, 1)
in_panel("bdelete"); expect(":bd when panel is last window", false, 0)
print("  remaining window buffer ft=" .. vim.bo.filetype .. " wins=" .. #vim.api.nvim_list_wins())
vim.cmd("Docker"); expect(":Docker after last-window :bd", true, 1)

-- width/position from config
vim.cmd("Docker"); require("docker").setup({ width = 30, position = "left" }); vim.cmd("Docker")
local _, wi = panel.handles(); print("  int width=" .. vim.api.nvim_win_get_width(wi) .. " (expect 30)"); vim.cmd("Docker")
require("docker").setup({ width = "50%" }); vim.cmd("Docker")
local _, wp = panel.handles(); print(string.format("  pct width=%d (expect floor(%d*0.5)=%d)", vim.api.nvim_win_get_width(wp), vim.o.columns, math.floor(vim.o.columns*0.5))); vim.cmd("Docker"); require("docker").setup({ width = 30, position = "left" }); vim.cmd("Docker")
local _, w3 = panel.handles()
print(string.format("  config: width=%d col=%d (left => 0)", vim.api.nvim_win_get_width(w3), vim.api.nvim_win_get_position(w3)[2]))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
