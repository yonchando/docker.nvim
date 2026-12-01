local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local spinner = require("docker.ui.spinner")
local cli = require("docker.cli")
local sections = require("docker.sections")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
-- spy on cli.run
local runs = 0
local real_run = cli.run
cli.run = function(...) runs = runs + 1; return real_run(...) end

local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function press(key, row)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    if row then vim.api.nvim_win_set_cursor(w, { row, 0 }) end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
local function row_of(text) for i, l in ipairs(lines()) do if l:find(text, 1, true) then return i end end end
local function wait_loaded(id) vim.wait(15000, function() return not tree.is_loading("section:" .. id) end, 10) end
local function docker_count(args)
    local out = vim.system(vim.list_extend({ "docker" }, args), { text = true }):wait().stdout
    local n = 0; for l in out:gmatch("[^\n]+") do n = n + 1 end; return n
end

vim.cmd("edit README.md"); vim.cmd("Docker")
for _, spec in ipairs(sections.ordered()) do
    local r = row_of(spec.title)
    local before = runs
    press("<CR>", r)
    check(spec.id .. ": spinner while loading", tree.is_loading("section:" .. spec.id) and lines()[r]:match(" [^%w%s]+$") ~= nil, vim.inspect(lines()[r]))
    wait_loaded(spec.id)
    local want = docker_count(spec.args)
    -- children = lines between this header and the next header (or end)
    local n, i = 0, r + 1
    local ls = lines()
    while ls[i] and ls[i]:sub(1, 2) == "  " do n = n + 1; i = i + 1 end
    check(spec.id .. ": " .. n .. " items listed (docker says " .. want .. ")", n == math.max(want, 1) and runs == before + 1 and lines()[r] == "▾ " .. spec.title .. " (" .. want .. ")", vim.inspect(ls[r + 1]))
    press("<CR>", r) -- collapse again
end
check("spinners all stopped", spinner.count() == 0)

local r = row_of("Images")
local before = runs
press("<CR>", r); press("<CR>", r); press("<CR>", r)
check("re-expand uses cache (no docker run)", runs == before and lines()[r]:find("^▾ Images %(%d+%)$") ~= nil and lines()[r + 1]:sub(1, 4) == "    ")
press("R", r + 1)
check("R on an item reloads its section", runs == before + 1 and tree.is_loading("section:images"))
check("old items stay visible while refreshing", lines()[r + 1]:sub(1, 4) == "    ")
press("R", r + 1); check("R while loading: no second job", runs == before + 1)
wait_loaded("images")

local rv = row_of("Volumes")
check("Volumes collapsed before R", lines()[rv]:find("^▸") ~= nil)
press("R", rv); check("R on collapsed header expands + loads", lines()[rv]:find("^▾") ~= nil and tree.is_loading("section:volumes"))
wait_loaded("volumes")

-- error node
vim.env.DOCKER_HOST = "unix://" .. vim.fn.tempname() .. ".sock"
local rn = row_of("Networks"); press("R", rn); wait_loaded("networks"); vim.env.DOCKER_HOST = nil
check("error shown as child node", lines()[rn + 1] == "    Docker daemon is not running", vim.inspect(lines()[rn + 1]))
local marks = vim.api.nvim_buf_get_extmarks((panel.handles()), -1, { rn, 0 }, { rn, -1 }, { details = true })
check("error highlighted DockerError", vim.iter(marks):any(function(m) return m[4].hl_group == "DockerError" end))
press("<CR>", rn + 1); check("<CR> on error line is a no-op", lines()[rn + 1] == "    Docker daemon is not running")
press("R", rn + 1); wait_loaded("networks")
check("R on error line recovers", lines()[rn + 1]:find("bridge", 1, true) ~= nil or lines()[rn + 1]:find("host", 1, true) ~= nil, vim.inspect(lines()[rn + 1]))

-- empty list
cli.run = function(args, cb) runs = runs + 1; vim.schedule(function() cb({ ok = true, items = {} }) end) end
press("R", rn); wait_loaded("networks")
check("empty result -> (none)", lines()[rn + 1] == "    (none)", vim.inspect(lines()[rn + 1]))
cli.run = function(...) runs = runs + 1; return real_run(...) end
press("R", rn); wait_loaded("networks")

-- close mid-load: job killed, no stale UI; reopen restores
local rc = row_of("Containers")
press("R", rc); check("containers loading", tree.is_loading("section:containers"))
vim.cmd("Docker"); vim.wait(100)
check("close mid-load: spinners stopped", spinner.count() == 0 and not panel.is_open())
before = runs
vim.cmd("Docker")
check("reopen: cached sections shown instantly, no docker run for them", runs == before + 0 or runs == before + 1)
check("reopen: expanded Images still has its items", (function() local i = row_of("Images"); return lines()[i]:find("^▾ Images %(%d+%)$") ~= nil and lines()[i + 1]:sub(1, 4) == "    " end)())

-- panel closed mid first load: reopen loads automatically
tree.clear_cache(); vim.cmd("Docker"); vim.cmd("Docker")
before = runs
check("reopen with expanded-but-uncached sections reloads them", runs > before or vim.iter({ "containers", "images", "volumes", "networks" }):any(function(s) return tree.is_loading("section:" .. s) end))
for _, s in ipairs({ "containers", "images", "volumes", "networks" }) do wait_loaded(s) end
check("…and they fill in", lines()[row_of("Images") + 1]:sub(1, 4) == "    ")

-- help lists R
press("?", 3)
local hl = vim.api.nvim_buf_get_lines(0, 0, -1, false)
check("? help lists R", vim.iter(hl):any(function(l) return l:find("R ", 1, true) and l:find("Refresh section", 1, true) end))
press("q")
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
