local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local function hl(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
local function styled(h) return h.italic or h.bold or h.underline or h.undercurl or h.strikethrough end
local panel = require("docker.ui.panel")
require("docker.cli").run = function(_, cb) vim.schedule(function() cb({ ok = true, items = {} }) end) end

vim.api.nvim_set_hl(0, "Comment", { fg = "#7a8090", italic = true })
vim.api.nvim_set_hl(0, "Special", { fg = "#ffaa00", bold = true, underline = true })
vim.api.nvim_set_hl(0, "DiagnosticOk", { fg = "#00cc66", italic = true })
vim.api.nvim_set_hl(0, "MyRed", { fg = "#ff0000" })
vim.api.nvim_set_hl(0, "DiagnosticError", { link = "MyRed" }) -- linked source
vim.cmd("Docker")
local c = hl("DockerCreated")
check("DockerCreated: Comment colour, not italic", c.fg == 0x7a8090 and not styled(c), vim.inspect(c))
local r = hl("DockerRunning")
check("DockerRunning: DiagnosticOk colour, not italic", r.fg == 0x00cc66 and not styled(r), vim.inspect(r))
for _, g in ipairs({ "DockerIcon", "DockerTitleIcon" }) do
    local h = hl(g); check(g .. ": Special colour, no bold/underline", h.fg == 0xffaa00 and not styled(h), vim.inspect(h))
end
local e = hl("DockerExited"); check("follows links (DiagnosticError -> MyRed)", e.fg == 0xff0000, vim.inspect(e))
local d = hl("DockerDetail"); check("DockerDetail (text) keeps italic", d.italic == true and d.fg == 0x7a8090)

-- user override kept
vim.cmd("Docker"); vim.cmd("hi clear")
vim.api.nvim_set_hl(0, "Comment", { fg = "#7a8090", italic = true })
vim.api.nvim_set_hl(0, "DockerCreated", { fg = "#123456", italic = true })
vim.cmd("Docker")
local u = hl("DockerCreated"); check("user override kept", u.fg == 0x123456 and u.italic == true, vim.inspect(u))
vim.cmd("Docker")

-- colorscheme change while open: write a tiny scheme to rtp
local dir = vim.fn.tempname(); vim.fn.mkdir(dir .. "/colors", "p")
vim.fn.writefile({ "hi clear", "let g:colors_name='dtest'", "hi Comment guifg=#445566 gui=italic", "hi Special guifg=#abcdef gui=bold" }, dir .. "/colors/dtest.vim")
vim.opt.rtp:append(dir)
vim.cmd("Docker")
vim.cmd("colorscheme dtest")
local c2 = hl("DockerCreated")
check("after :colorscheme: new colour, still not italic", c2.fg == 0x445566 and not styled(c2), vim.inspect(c2))
local i2 = hl("DockerIcon"); check("after :colorscheme: icon not bold", i2.fg == 0xabcdef and not styled(i2), vim.inspect(i2))
check("panel still open and rendered", panel.is_open() and vim.api.nvim_buf_get_lines((panel.handles()), 0, 1, false)[1]:find("Docker", 1, true) ~= nil)

-- source without fg -> link fallback
vim.cmd("Docker"); vim.cmd("hi clear"); vim.api.nvim_set_hl(0, "Comment", {})
local ok = pcall(vim.cmd, "Docker")
local f = vim.api.nvim_get_hl(0, { name = "DockerCreated" })
check("no-fg source falls back to link, no error", ok and f.link == "Comment", vim.inspect(f))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
