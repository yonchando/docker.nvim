local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local spinner = require("docker.ui.spinner")
local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end

-- unit: spinner
require("docker").setup({ spinner = { frames = { "a", "b", "c" }, interval = 20 } })
local seen = {}
local sp = spinner.start(function(f) table.insert(seen, f) end)
check("first frame immediate", seen[1] == "a")
vim.wait(150, function() return #seen >= 5 end)
check("frames cycle a,b,c,a,b", table.concat(seen, "", 1, 5) == "abcab", table.concat(seen))
check("count == 1", spinner.count() == 1)
sp.stop(); sp.stop()
local n = #seen; vim.wait(100)
check("stop halts frames (idempotent)", #seen == n and spinner.count() == 0)
local s1 = spinner.start(function() end); local s2 = spinner.start(function() end)
spinner.stop_all(); check("stop_all", spinner.count() == 0)
local calls = 0
spinner.start(function() calls = calls + 1; if calls == 2 then error("boom") end end)
vim.wait(150); check("erroring on_frame stops spinner", calls == 2 and spinner.count() == 0, "calls=" .. calls)

-- tree integration, with a fake docker that answers after 1.5s (deterministic spinner timing)
require("docker").setup({})
require("docker.cli").run = function(_, cb)
    local cancelled = false
    vim.defer_fn(function() if not cancelled then cb({ ok = true, items = { { ID = "x", Names = "fake", Image = "img", Status = "Up" } } }) end end, 1500)
    return { kill = function() cancelled = true; vim.schedule(function() cb({ ok = false, items = {}, err = "docker was stopped" }) end) end }
end
local tree = require("docker.ui.tree")
local frames = require("docker.config").options.spinner.frames
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(title) for i, l in ipairs(lines()) do if l:find(title, 1, true) and l:sub(1, 2) ~= "  " then return i end end end
local function line(title) return lines()[row(title)] end
local function press(key, title)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    vim.api.nvim_win_set_cursor(w, { row(title), 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
local function has_frame(l) for _, f in ipairs(frames) do if l:find(" " .. f, 1, true) then return f end end end

vim.cmd("edit README.md"); vim.cmd("Docker")
press("<CR>", "Containers")
local f1 = has_frame(line("Containers"))
check("expand shows spinner after header", f1 ~= nil and line("Containers"):find("^▾ Containers ") ~= nil, vim.inspect(line("Containers")))
check("spinner highlighted", (function()
    local r = row("Containers") - 1
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks((panel.handles()), -1, { r, 0 }, { r, -1 }, { details = true })) do
        if m[4].hl_group == "DockerSpinner" then return true end end end)())
vim.wait(300)
local f2 = has_frame(line("Containers"))
check("spinner animates", f2 ~= nil and f2 ~= f1, tostring(f1) .. " -> " .. tostring(f2))
check("other headers untouched", line("Images") == "▸ Images")
press("<CR>", "Containers"); check("collapse while loading keeps spinner", has_frame(line("Containers")) ~= nil and line("Containers"):find("^▸ Containers") ~= nil)
press("<CR>", "Containers"); check("re-expand while loading: still one spinner", spinner.count() == 1)
vim.wait(2000, function() return not tree.is_loading("section:containers") end)
check("load ends: spinner gone, item shown", line("Containers") == "▾ Containers (1)" and spinner.count() == 0 and lines()[row("Containers") + 1]:find("fake", 1, true) ~= nil)

press("o", "Images"); check("Images loading", tree.is_loading("section:images"))
vim.cmd("Docker"); check("closing panel stops spinners", spinner.count() == 0 and not tree.is_loading("section:images"))
vim.wait(1800)
vim.cmd("Docker"); check("reopen: Images reloads (was cut off), expand kept", line("Images"):find("^▾ Images") ~= nil and tree.is_loading("section:images"))
vim.wait(2000, function() return not tree.is_loading("section:images") end)
press("o", "Volumes"); local _, w = panel.handles(); vim.api.nvim_set_current_win(w); vim.cmd("bdelete"); vim.wait(30)
check(":bd while loading stops spinners", spinner.count() == 0)
vim.wait(1800)
check("stale fake job is harmless", not panel.is_open() and spinner.count() == 0)
tree.clear_cache(); require("docker").setup({ spinner = { frames = { "*" }, interval = 30 } }); vim.cmd("Docker")
press("R", "Networks"); check("custom single frame", line("Networks") == "▾ Networks *", vim.inspect(line("Networks")))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
