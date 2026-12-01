local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local panel = require("docker.ui.panel")
local spinner = require("docker.ui.spinner")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function top(name) for i, l in ipairs(lines()) do if l:match("^%S+ " .. name) then return i end end end
local function press(key, r)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w); vim.api.nvim_win_set_cursor(w, { r, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
vim.cmd("Docker")
for _, s in ipairs({ { "Volumes", "volume" }, { "Networks", "network" } }) do
    press("<CR>", top(s[1])); vim.wait(15000, function() return spinner.count() == 0 end, 10)
    local want = {}
    for l in vim.system({ "docker", s[2], "ls", "--format", "{{.Name}}|{{.Driver}}" }, { text = true }):wait().stdout:gmatch("[^\n]+") do
        local n, d = l:match("^(.-)|(.*)$"); want[n] = d
    end
    local r = top(s[1]); local i, n, bad = r + 1, 0, 0
    while lines()[i] and lines()[i]:sub(1, 2) == "  " do
        local name, driver = lines()[i]:match("^    (%S+) %((.-)%)$")
        local grey = false
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks((panel.handles()), -1, { i - 1, 0 }, { i - 1, -1 }, { details = true })) do
            if m[4].hl_group == "DockerDetail" then grey = true end
        end
        if not (name and want[name] == driver and grey) then bad = bad + 1; print("  bad: " .. lines()[i]) end
        n = n + 1; i = i + 1
    end
    check(string.format("%s: %d lines = name (driver), grey", s[1], n), bad == 0 and n == vim.tbl_count(want) and lines()[r] == "▾ " .. s[1] .. " (" .. n .. ")", lines()[r + 1])
end
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
