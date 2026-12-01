local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
require("docker").setup({ width = 40 })
local panel = require("docker.ui.panel")
require("docker.cli").run = function(_, cb) vim.schedule(function() cb({ ok = true, items = {} }) end); return nil end
local help = require("docker.ui.help")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function body() local l = lines(); local out = {}; for i = 3, #l do if l[i]:sub(1, 2) ~= "  " then out[#out + 1] = (l[i]:gsub(" [^%w%s]+$", ""):gsub(" %(%d+%)$", "")) end end; return out end -- strip spinner frame
local function press(key, row)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    if row then vim.api.nvim_win_set_cursor(w, { row, 0 }) end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
local function float_wins()
    local n = 0
    for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_config(w).relative ~= "" then n = n + 1 end
    end
    return n
end
local function help_bufs()
    local n = 0
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "docker-help" then n = n + 1 end
    end
    return n
end

vim.cmd("edit README.md"); vim.cmd("Docker")
local _, pw = panel.handles()
local l = lines()
check("title left part", l[1]:sub(1, #"\u{f0868} Docker") == "\u{f0868} Docker", vim.inspect(l[1]))
check("title right part", l[1]:sub(-#"\u{f0625} Help <?>") == "\u{f0625} Help <?>")
check("title width == panel width (40)", vim.fn.strdisplaywidth(l[1]) == 40, tostring(vim.fn.strdisplaywidth(l[1])))
check("line 2 blank", l[2] == "")
check("sections on lines 3-6", vim.deep_equal(body(), { "▸ Containers", "▸ Images", "▸ Volumes", "▸ Networks" }))
check("cursor starts on line 3", vim.api.nvim_win_get_cursor(pw)[1] == 3)
press("<CR>", 1); check("<CR> on title no-op", vim.deep_equal(body(), { "▸ Containers", "▸ Images", "▸ Volumes", "▸ Networks" }) and lines()[2] == "")
press("<CR>", 2); check("<CR> on blank line no-op", vim.deep_equal(body(), { "▸ Containers", "▸ Images", "▸ Volumes", "▸ Networks" }))
press("<CR>", 3); check("<CR> line 3 expands Containers", body()[1] == "▾ Containers")
press("o", 5); check("o line 5 expands Volumes", vim.deep_equal(body(), { "▾ Containers", "▸ Images", "▾ Volumes", "▸ Networks" }))
press("<CR>", 3); check("title still intact after toggles", vim.fn.strdisplaywidth(lines()[1]) == 40 and lines()[2] == "")

-- resize re-renders title
vim.api.nvim_win_set_width(pw, 50); vim.api.nvim_exec_autocmds("WinResized", {}) -- headless: event.windows may be empty
vim.cmd("doautocmd WinResized")
-- call render directly in case headless doesn't populate v:event.windows
require("docker.ui.tree").render()
check("title follows width 50", vim.fn.strdisplaywidth(lines()[1]) == 50, tostring(vim.fn.strdisplaywidth(lines()[1])))
vim.api.nvim_win_set_width(pw, 40); require("docker.ui.tree").render()

-- help float
press("?", 3)
check("? opens float (content + border)", help.is_open() and float_wins() == 2)
local fw = vim.api.nvim_get_current_win()
local cfg = vim.api.nvim_win_get_config(fw)
local bcfg = vim.api.nvim_win_get_config(cfg.win)
check("border float anchored to panel window", bcfg.relative == "win" and bcfg.win == pw, "win=" .. tostring(bcfg.win))
check("centred in panel", bcfg.col == math.floor((40 - bcfg.width) / 2), "col=" .. bcfg.col .. " w=" .. bcfg.width)
check("content inside border", cfg.relative == "win" and cfg.row == 1 and cfg.col == 1)
check("float focused", vim.bo[vim.api.nvim_win_get_buf(fw)].filetype == "docker-help")
local hl = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(fw), 0, -1, false)
for _, x in ipairs(hl) do print("    |" .. x .. "|") end
local joined = table.concat(hl, "\n")
check("lists <CR> / o, R, ?, q (+ actions)", #hl == 10 and joined:find("<CR> / o  Expand / collapse", 1, true) and joined:find("Refresh section", 1, true)
    and joined:find("Show this help", 1, true) and joined:find("Close panel", 1, true) and joined:find("Container logs", 1, true))
check("float fits in panel", vim.api.nvim_win_get_width(fw) <= 40 - 4)
for _, key in ipairs({ "?", "q", "<Esc>" }) do
    if not help.is_open() then press("?", 3) end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
    vim.wait(20)
    check("'" .. key .. "' closes float, focus back to panel", not help.is_open() and float_wins() == 0 and vim.api.nvim_get_current_win() == pw and help_bufs() == 0)
end
press("?", 3); vim.cmd("wincmd t"); vim.wait(30)  -- jump to the editor window (wincmd t = top-left)
check("leaving float closes it, focus stays where user went", not help.is_open() and float_wins() == 0 and vim.api.nvim_get_current_win() ~= pw)
press("?", 3); vim.cmd("Docker"); vim.wait(30)
check(":Docker with float open closes both", not panel.is_open() and float_wins() == 0 and help_bufs() == 0)
vim.cmd("Docker"); press("?", 3); local _, w2 = panel.handles(); vim.api.nvim_set_current_win(w2); vim.cmd("bdelete"); vim.wait(30)
check(":bd panel with float open closes both", not panel.is_open() and float_wins() == 0 and help_bufs() == 0)
vim.cmd("Docker"); check("cursor on line 3 after reopen", vim.api.nvim_win_get_cursor(select(2, panel.handles()))[1] == 3)
check("expand state kept (Volumes)", body()[3] == "▾ Volumes")
vim.cmd("Docker"); require("docker").setup({ width = 30 }); vim.cmd("Docker")
check("title width == 30 after setup", vim.fn.strdisplaywidth(lines()[1]) == 30)
vim.cmd("Docker"); require("docker").setup({ width = 18 }); vim.cmd("Docker"); press("?", 3)
check("narrow panel (<20): ? does nothing", not help.is_open())
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
