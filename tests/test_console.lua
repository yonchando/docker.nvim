-- Bottom docker-console split + cli.run streaming (no docker needed).
local console = require("docker.ui.console")
local config = require("docker.config")
local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local function buf_lines()
    local b = console.handles()
    return b and vim.api.nvim_buf_get_lines(b, 0, -1, false) or {}
end
local function count_console_wins()
    local n = 0
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "docker-console" then n = n + 1 end
    end
    return n
end

local start_win = vim.api.nvim_get_current_win()
local task = console.begin("docker start web")
local bufnr, winid = console.handles()
check("begin opens the console", console.is_open())
check("filetype docker-console", bufnr and vim.bo[bufnr].filetype == "docker-console")
check("focus stays", vim.api.nvim_get_current_win() == start_win)
check("at the bottom", winid and vim.fn.win_screenpos(winid)[1] > vim.fn.win_screenpos(start_win)[1])
check("height from config", winid and vim.api.nvim_win_get_height(winid) == config.options.console.height)
check("not modifiable", bufnr and vim.bo[bufnr].modifiable == false)
check("header line", (buf_lines()[1] or ""):find("$ docker start web", 1, true) ~= nil, buf_lines()[1])
task.write("web")
task.finish({ ok = true, items = {} })
local l = buf_lines()
check("output + status", l[2] == "web" and l[3] == "✓ done", vim.inspect(l))

local t2 = console.begin("compose up -d db")
t2.finish({ ok = false, items = {}, err = "boom", code = 1 })
l = buf_lines()
check("second block appended", #l == 6 and l[4] == "" and l[6] == "✗ boom (exit 1)", vim.inspect(l))

-- closed from outside, history survives, reopens exactly once
vim.api.nvim_set_current_win(winid)
vim.cmd("bd")
vim.wait(50)
check(":bd closes", not console.is_open())
console.begin("docker start x")
check("reopens once", count_console_wins() == 1)
check("history restored", #buf_lines() == 8, vim.inspect(buf_lines()))
vim.api.nvim_set_current_win((select(2, console.handles())))
vim.cmd("q")
vim.wait(50)
check(":q closes", not console.is_open())
console.toggle()
check("toggle opens", console.is_open() and count_console_wins() == 1)
console.toggle()
check("toggle closes", not console.is_open() and count_console_wins() == 0)

-- :DockerConsole toggles from anywhere
vim.cmd("runtime plugin/docker.lua")
vim.cmd("DockerConsole")
check(":DockerConsole opens", console.is_open() and count_console_wins() == 1)
vim.cmd("DockerConsole")
check(":DockerConsole closes", not console.is_open())

-- cancel: kills the newest running task, <C-c> mapped in the console
local killed = {}
local function fake_job(name) return { kill = function(_, sig) table.insert(killed, name .. ":" .. sig) end } end
local ta = console.begin("compose up -d a"); ta.set_job(fake_job("a"))
local tb = console.begin("compose up -d b"); tb.set_job(fake_job("b"))
check("two running", console.running_count() == 2)
check("<C-c> mapped in console", vim.api.nvim_buf_call((console.handles()), function()
    return vim.fn.maparg("<C-c>", "n", false, true).buffer == 1
end))
check("cancel kills newest", console.cancel() and vim.deep_equal(killed, { "b:15" }), vim.inspect(killed))
check("cancel twice is a no-op", not tb.cancel())
tb.finish({ ok = false, items = {}, err = "docker was stopped", code = 143 })
check("cancelled task finishes as cancelled", console.lines()[#console.lines()].text == "✗ cancelled")
check("next cancel takes the older task", console.cancel() and killed[2] == "a:15")
ta.finish({ ok = false, items = {}, err = "docker was stopped", code = 143 })
local notified
local orig = vim.notify; vim.notify = function(m) notified = m end
check("nothing running", console.running_count() == 0 and not console.cancel() and notified:find("nothing running", 1, true))
vim.notify = orig
console.close()

config.setup({ console = { enabled = false } })
local t3 = console.begin("docker start y")
t3.write("hidden")
check("disabled: no split", not console.is_open())
check("disabled: still logged", console.lines()[#console.lines()].text == "hidden")
config.setup({})

-- streaming
local got, done = {}, nil
cli.run({ "-c", "printf 'a\\nb'; printf 'err1\\n' >&2; printf 'x\\ry\\n'; printf tail" }, function(r) done = r end, {
    cmd = { "sh" },
    parse = "raw",
    on_output = function(line) table.insert(got, line) end,
})
vim.wait(3000, function() return done ~= nil end)
table.sort(got)
check("stream ok", done and done.ok)
check("stream lines", vim.deep_equal(got, { "a", "bx", "err1", "tail", "y" }), vim.inspect(got))
check("stdout kept", done and done.stdout == "a\nbx\ry\ntail", done and vim.inspect(done.stdout))
check("stderr kept", done and done.stderr == "err1\n")

-- quit: only jobs still in progress are cancelled
vim.cmd("runtime plugin/docker.lua")
local r_ok, r_err
local jo = cli.run({ "-c", "exit 0" }, function(r) r_ok = r end, { cmd = { "sh" }, parse = "raw" })
local je = cli.run({ "-c", "echo bad >&2; exit 3" }, function(r) r_err = r end, { cmd = { "sh" }, parse = "raw" })
vim.wait(3000, function() return r_ok and r_err end)
local spied = 0
for _, j in ipairs({ jo, je }) do
    local orig_kill = j.kill
    j.kill = function(...) spied = spied + 1; return orig_kill(...) end
end
check("finished jobs untracked", cli.running_count() == 0)
check("kill_all ignores finished jobs", cli.kill_all() == 0 and spied == 0)
check("finished results unchanged", r_ok.ok and not r_err.ok and r_err.err == "bad", vim.inspect(r_err and r_err.err))

local slow
local slow_job = cli.run({ "-c", "sleep 30" }, function(r) slow = r end, { cmd = { "sh" }, parse = "raw" })
check("in-progress job tracked", cli.running_count() == 1)
vim.cmd("doautocmd VimLeavePre")
-- The point is that the process dies. When a job is killed right after it starts,
-- vim.system sometimes reports the exit late, so also accept "process is gone"
-- (no /proc entry, or a zombie) instead of waiting for the callback.
local function proc_dead(pid)
    local f = io.open("/proc/" .. pid .. "/stat")
    if not f then return true end
    local st = f:read("*a"):match("^%d+ %b() (%S)"); f:close()
    return st == "Z" or st == "X"
end
vim.wait(2000, function() return slow ~= nil or proc_dead(slow_job.pid) end)
check("VimLeavePre cancels it", cli.running_count() == 0 and (slow and slow.err == "docker was stopped" or (not slow and proc_dead(slow_job.pid))), vim.inspect(slow and slow.err))

-- end to end: a child nvim quits with :qa! while a command runs
local pidfile = vim.fn.tempname()
local script = vim.fn.tempname() .. ".lua"
vim.fn.writefile({
    "vim.cmd('runtime plugin/docker.lua')",
    "require('docker.cli').run({ '-c', 'echo $$ > " .. pidfile .. "; exec sleep 30' }, function() end, { cmd = { 'sh' }, parse = 'raw' })",
    "vim.wait(3000, function() return vim.fn.filereadable('" .. pidfile .. "') == 1 and #vim.fn.readfile('" .. pidfile .. "') > 0 end)",
    "vim.cmd('qa!')",
}, script)
local rtp = vim.o.runtimepath
vim.system({ "nvim", "--headless", "-u", "NONE", "--cmd", "set rtp=" .. rtp, "-c", "luafile " .. script }):wait(10000)
local pid = tonumber((vim.fn.readfile(pidfile)[1] or ""))
local gone = pid and vim.wait(2000, function() return vim.system({ "kill", "-0", tostring(pid) }):wait().code ~= 0 end, 50)
check(":qa! kills the running command", pid ~= nil and gone, tostring(pid))
if pid and not gone then vim.system({ "kill", "-9", tostring(pid) }):wait() end
vim.fn.delete(pidfile); vim.fn.delete(script)

print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
