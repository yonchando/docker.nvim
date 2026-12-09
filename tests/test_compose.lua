-- :DockerCompose: buffer checks, validation, services list, toggle robustness, `s` up.
-- cli.run is stubbed (no docker daemon needed; never runs a real `compose up`).
local fails = 0
local function check(name, ok, extra)
    if not ok then fails = fails + 1 end
    print(string.format("%s %s%s", ok and "PASS" or "FAIL", name, extra and ("  " .. extra) or ""))
end

local cli = require("docker.cli")
require("docker.compose.cmd").resolve = function() return { "docker", "compose" } end
local calls = {}
local ps_out = ""
local up_result = { ok = true }
local up_hold = false -- `up` never finishes until killed
local down_result = { ok = true }
local down_hold = false
cli.run = function(args, cb, opts)
    table.insert(calls, { args = args, opts = opts })
    local file = args[2]
    local verb = args[3]
    local result
    if verb == "config" then
        local text = table.concat(vim.fn.readfile(file), "\n")
        if text:find("BROKEN", 1, true) then
            result = { ok = false, err = "yaml: line 1: did not find expected node content" }
        else
            local out = {}
            for name in text:gmatch("\n  ([%w_-]+):") do table.insert(out, name) end
            result = { ok = true, stdout = table.concat(out, "\n") .. "\n" }
        end
    elseif verb == "ps" then
        result = { ok = true, stdout = ps_out }
    elseif verb == "down" and down_hold then
        local killed = false
        return { kill = function()
            if killed then return end
            killed = true
            vim.schedule(function() cb({ ok = false, items = {}, err = "docker was stopped", code = 143 }) end)
        end }
    elseif verb == "down" then
        result = down_result
        if opts and opts.on_output then
            vim.schedule(function() opts.on_output("Container " .. args[#args] .. "  Removed") end)
        end
    elseif verb == "up" and up_hold then
        local killed = false
        return { kill = function()
            if killed then return end
            killed = true
            vim.schedule(function() cb({ ok = false, items = {}, err = "docker was stopped", code = 143 }) end)
        end }
    elseif verb == "up" then
        result = up_result
        if opts and opts.on_output then
            vim.schedule(function() opts.on_output("Container " .. args[#args] .. "  Started") end)
        end
    end
    vim.schedule(function() cb(vim.tbl_extend("keep", result, { items = {} })) end)
    return { kill = function() end }
end

local notes = {}
local orig_notify = vim.notify
vim.notify = function(msg, level) table.insert(notes, { msg = msg, level = level }) end

local panel = require("docker.compose.panel")
local tree = require("docker.compose.tree")
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function write(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    return path
end
local good = write("my-stack.yml", { "services:", "  web:", "    image: nginx", "  db:", "    image: redis" })
local other = write("compose.yaml", { "services:", "  api:", "    image: nginx" })
local broken = write("broken.yaml", { "BROKEN" })
local empty = write("empty.yaml", { "services: {}" })
local txt = write("notes.txt", { "services:", "  web:" })

local function settle()
    vim.wait(200, function() return false end, 10)
end
local function panels()
    local w, b = 0, 0
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "docker-compose-panel" then w = w + 1 end
    end
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "docker-compose-panel" then b = b + 1 end
    end
    return w, b
end
local function lines()
    local b = panel.handles()
    return b and vim.api.nvim_buf_get_lines(b, 0, -1, false) or {}
end
local function last_note()
    return notes[#notes] and notes[#notes].msg or ""
end

-- parsing
check("parse_services", vim.deep_equal(tree.parse_services("db\nweb\n\n"), { "db", "web" }))
local st = tree.parse_ps('{"Service":"web","State":"running","Status":"Up 1 minute"}\n{"Service":"db","State":"exited","Status":"Exited (0)"}\n')
check("parse_ps json lines", st.web.State == "running" and st.db.Status == "Exited (0)")
st = tree.parse_ps('[{"Service":"web","State":"exited"},{"Service":"web","State":"running"}]')
check("parse_ps array, running replica wins", st.web.State == "running")
check("parse_ps empty", next(tree.parse_ps("")) == nil)

-- buffer checks (no docker call)
vim.cmd("edit " .. txt)
calls = {}
vim.cmd("DockerCompose"); settle()
check("non-YAML buffer rejected", not panel.is_open() and #calls == 0 and last_note():find("not a YAML", 1, true) ~= nil, last_note())
vim.cmd("edit " .. good)
vim.api.nvim_buf_set_lines(0, -1, -1, false, { "# edit" })
vim.cmd("DockerCompose"); settle()
check("modified buffer rejected", not panel.is_open() and last_note():find("save the file", 1, true) ~= nil, last_note())
vim.cmd("edit! " .. good)

-- validation by content
vim.cmd("edit " .. broken); vim.cmd("DockerCompose"); settle()
check("invalid compose file rejected", not panel.is_open() and last_note():find("not a valid compose file", 1, true) ~= nil, last_note())
vim.cmd("edit " .. empty); vim.cmd("DockerCompose"); settle()
check("no services rejected", not panel.is_open() and last_note():find("no services", 1, true) ~= nil, last_note())

-- valid file with any name
ps_out = '{"Service":"web","State":"running","Status":"Up 2 minutes"}\n'
vim.cmd("edit " .. good); calls = {}
vim.cmd("DockerCompose"); settle()
local l = lines()
check("valid file opens panel", panel.is_open())
check("validated with config --services", vim.deep_equal(calls[1] and calls[1].args, { "-f", good, "config", "--services" }) and vim.deep_equal(calls[1].opts.cmd, { "docker", "compose" }))
check("title line", (l[1] or ""):find("Docker-Compose", 1, true) ~= nil, l[1])
check("file line", (l[2] or ""):find("my-stack.yml", 1, true) ~= nil, l[2])
check("services header with count", (l[4] or ""):find("Services (2)", 1, true) ~= nil, l[4])
check("running service shows status", (l[5] or ""):find("web (Up 2 minutes)", 1, true) ~= nil, l[5])
check("missing service shows not created", (l[6] or ""):find("db (not created)", 1, true) ~= nil, l[6])
check("cursor on Services", vim.api.nvim_win_get_cursor(0)[1] == tree.FIRST_LINE)
check("filetype", vim.bo.filetype == "docker-compose-panel")

-- toggle: from the panel, from the same file
vim.cmd("DockerCompose"); settle()
check(":DockerCompose in panel closes", not panel.is_open())
vim.cmd("DockerCompose"); settle()
check(":DockerCompose from the file reopens", panel.is_open())
vim.cmd("wincmd p"); vim.cmd("DockerCompose"); settle()
check(":DockerCompose from same file closes", not panel.is_open())

-- re-target from another compose file
vim.cmd("DockerCompose"); settle()
vim.cmd("wincmd p"); vim.cmd("edit " .. other); vim.cmd("DockerCompose"); settle()
local w = panels()
check("other compose file re-targets", panel.is_open() and w == 1 and tree.file() == other and (lines()[5] or ""):find("api", 1, true) ~= nil)
vim.cmd("wincmd p"); vim.cmd("edit " .. good); vim.cmd("DockerCompose"); settle()

-- closing from outside
for _, cmd in ipairs({ "bdelete", "bwipeout", "quit", "close" }) do
    if not panel.is_open() then vim.cmd("edit " .. good); vim.cmd("DockerCompose"); settle() end
    local _, win = panel.handles(); vim.api.nvim_set_current_win(win)
    pcall(vim.cmd, cmd); settle()
    local pw, pb = panels()
    check(":" .. cmd .. " in panel closes cleanly", not panel.is_open() and pw == 0 and pb == 0)
    if vim.bo.filetype ~= "yaml" and vim.api.nvim_buf_get_name(0) ~= good then vim.cmd("edit " .. good) end
    vim.cmd("DockerCompose"); settle()
    check(":DockerCompose reopens after :" .. cmd, panel.is_open() and select(1, panels()) == 1)
end

-- s = up on the service under the cursor
local _, win = panel.handles(); vim.api.nvim_set_current_win(win)
vim.api.nvim_win_set_cursor(win, { tree.FIRST_LINE, 0 })
notes = {}
vim.api.nvim_feedkeys("s", "x", false)
check("s on header warns", last_note():find("no service", 1, true) ~= nil, last_note())
vim.fn.search("db ("); calls = {}
vim.api.nvim_feedkeys("s", "x", false)
check("s spinner + busy", tree.is_loading("services:db") and tree.is_busy("db"))
vim.api.nvim_feedkeys("s", "x", false)
check("second s while busy is ignored", #calls == 1 and last_note():find("already starting", 1, true) ~= nil)
check("up args", vim.deep_equal(calls[1].args, { "-f", good, "up", "-d", "db" }))
check("up raw + long timeout", calls[1].opts.parse == "raw" and calls[1].opts.timeout == tree.UP_TIMEOUT)
ps_out = '{"Service":"web","State":"running","Status":"Up"}\n{"Service":"db","State":"running","Status":"Up 1 second"}\n'
settle()
check("up done: not busy, info", not tree.is_busy("db") and last_note():find("db is up", 1, true) ~= nil, last_note())
local console_text = table.concat(vim.tbl_map(function(l) return l.text end, require("docker.ui.console").lines()), "\n")
check("up opens the console", require("docker.ui.console").is_open())
check("up output in console", console_text:find("$ compose up -d db\nContainer db  Started\n✓ done", 1, true) ~= nil, console_text)
check("status reloaded after up", vim.tbl_contains(vim.tbl_map(function(c) return c.args[3] end, calls), "ps") and table.concat(lines(), "\n"):find("db (Up 1 second)", 1, true) ~= nil)
calls = {}; notes = {}
local nconsole = #require("docker.ui.console").lines()
vim.fn.search("db ("); vim.api.nvim_feedkeys("s", "x", false); settle()
check("s on running service -> no up", #calls == 0 and #require("docker.ui.console").lines() == nconsole, vim.inspect(calls))
check("s on running service notifies INFO", notes[#notes] and notes[#notes].level == vim.log.levels.INFO and last_note():find("db is already running", 1, true) ~= nil, last_note())
ps_out = '{"Service":"web","State":"exited","Status":"Exited (0)"}\n{"Service":"db","State":"exited","Status":"Exited (0)"}\n'
vim.api.nvim_feedkeys("R", "x", false); settle()
up_result = { ok = false, err = "pull access denied" }
vim.fn.search("web ("); vim.api.nvim_feedkeys("s", "x", false); settle()
check("up failure in console", require("docker.ui.console").lines()[#require("docker.ui.console").lines()].text == "✗ pull access denied")
check("up failure notifies error", notes[#notes].level == vim.log.levels.ERROR and last_note():find("pull access denied", 1, true) ~= nil, last_note())

-- R refresh reloads services + status
calls = {}
vim.api.nvim_feedkeys("R", "x", false); settle()
local verbs = vim.tbl_map(function(c) return c.args[3] end, calls)
check("R reloads config + ps", vim.tbl_contains(verbs, "config") and vim.tbl_contains(verbs, "ps"))

-- a running `up` survives close/reopen, and <C-c> cancels it
up_hold = true
vim.fn.search("db ("); vim.api.nvim_feedkeys("s", "x", false); settle()
check("held up is busy", tree.is_busy("db") and tree.is_loading("services:db"))
vim.api.nvim_feedkeys("q", "x", false); settle()
check("panel closed while up runs", not panel.is_open() and tree.is_busy("db"))
vim.cmd("edit " .. vim.fn.fnameescape(good)); vim.cmd("DockerCompose"); settle()
check("reopen restores the up spinner", panel.is_open() and tree.is_loading("services:db"))
vim.api.nvim_set_current_win(select(2, panel.handles()))
vim.fn.search("db ("); notes = {}
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-c>", true, false, true), "x", false); settle()
check("<C-c> cancels up", not tree.is_busy("db") and not tree.is_loading("services:db"))
check("cancel notifies WARN", notes[#notes] and notes[#notes].level == vim.log.levels.WARN and last_note():find("up cancelled", 1, true) ~= nil, last_note())
local cl = require("docker.ui.console").lines()
check("console shows cancelled", cl[#cl].text == "✗ cancelled" and cl[#cl - 1].text:find("^C cancelling", 1, true) ~= nil, vim.inspect(cl[#cl]))
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-c>", true, false, true), "x", false)
check("<C-c> with nothing running warns", last_note():find("nothing running for db", 1, true) ~= nil, last_note())
up_hold = false
up_result = { ok = true }

-- r = restart: down, then up -d
local cw = select(2, panel.handles()); vim.api.nvim_set_current_win(cw)
vim.api.nvim_win_set_cursor(cw, { tree.FIRST_LINE, 0 }); notes = {}
vim.api.nvim_feedkeys("r", "x", false)
check("r on header warns", last_note():find("no service", 1, true) ~= nil, last_note())
vim.fn.search("db ("); calls = {}; notes = {}
vim.api.nvim_feedkeys("r", "x", false)
check("r spinner + busy", tree.is_loading("services:db") and tree.is_busy("db"))
vim.api.nvim_feedkeys("r", "x", false)
check("second r while busy is ignored", #calls == 1 and last_note():find("already restarting", 1, true) ~= nil, last_note())
vim.api.nvim_feedkeys("s", "x", false)
check("s while restarting is ignored", #calls == 1)
settle()
check("r runs down then up", calls[1] and vim.deep_equal(calls[1].args, { "-f", good, "down", "db" })
    and calls[2] and vim.deep_equal(calls[2].args, { "-f", good, "up", "-d", "db" }), vim.inspect(calls[2]))
check("r steps raw + long timeout", calls[1].opts.parse == "raw" and calls[2].opts.timeout == tree.UP_TIMEOUT)
check("r done: not busy, info", not tree.is_busy("db") and not tree.is_loading("services:db")
    and last_note():find("db restarted", 1, true) ~= nil, last_note())
console_text = table.concat(vim.tbl_map(function(l) return l.text end, require("docker.ui.console").lines()), "\n")
check("r output in console", console_text:find("$ compose down db && up -d db\nContainer db  Removed\nContainer db  Started\n✓ done", 1, true) ~= nil, console_text)
check("r reloads status", vim.tbl_contains(vim.tbl_map(function(c) return c.args[3] end, calls), "ps"))
down_result = { ok = false, err = "no such service" }
calls = {}
vim.fn.search("db ("); vim.api.nvim_feedkeys("r", "x", false); settle()
local verbs_r = vim.tbl_map(function(c) return c.args[3] end, calls)
check("failed down skips up", vim.tbl_contains(verbs_r, "down") and not vim.tbl_contains(verbs_r, "up"), vim.inspect(verbs_r))
check("failed down notifies error", notes[#notes].level == vim.log.levels.ERROR and last_note():find("no such service", 1, true) ~= nil, last_note())
down_result = { ok = true }; down_hold = true; calls = {}; notes = {}
vim.fn.search("db ("); vim.api.nvim_feedkeys("r", "x", false); settle()
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-c>", true, false, true), "x", false); settle()
verbs_r = vim.tbl_map(function(c) return c.args[3] end, calls)
check("<C-c> cancels restart, no up", not tree.is_busy("db") and not vim.tbl_contains(verbs_r, "up"), vim.inspect(verbs_r))
check("restart cancel notifies WARN", last_note():find("restart cancelled", 1, true) ~= nil, last_note())
check("console has no running task", require("docker.ui.console").running_count() == 0)
down_hold = false

-- l = follow the service's logs in a terminal split
check("_logs_cmd builds compose logs -f", vim.deep_equal(tree._logs_cmd({ "docker", "compose" }, "/x/c.yml", "db"),
    { "docker", "compose", "-f", "/x/c.yml", "logs", "-f", "--tail", "200", "db" }))
local logs_args
tree._logs_cmd = function(cmd, file, service)
    logs_args = { cmd, file, service }
    return { "sh", "-c", "echo hello-" .. service .. "; sleep 30" }
end
local pw = select(2, panel.handles())
vim.api.nvim_set_current_win(pw)
vim.fn.search("db ("); vim.api.nvim_feedkeys("l", "x", false)
local lw, lb = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
vim.wait(2000, function() return table.concat(vim.api.nvim_buf_get_lines(lb, 0, -1, false), "\n"):find("hello-db", 1, true) ~= nil end)
check("l opens a logs terminal", lw ~= pw and vim.bo[lb].buftype == "terminal" and vim.bo[lb].filetype == "docker-logs")
check("l logs args", logs_args and vim.deep_equal(logs_args[1], { "docker", "compose" }) and logs_args[2] == good and logs_args[3] == "db", vim.inspect(logs_args))
check("l buffer name", vim.api.nvim_buf_get_name(lb):find("docker-logs://compose/my-stack.yml/db", 1, true) ~= nil, vim.api.nvim_buf_get_name(lb))
check("l shows output", table.concat(vim.api.nvim_buf_get_lines(lb, 0, -1, false), "\n"):find("hello-db", 1, true) ~= nil)
check("l split spans the full editor width", vim.api.nvim_win_get_position(lw)[2] == 0 and vim.api.nvim_win_get_width(lw) == vim.o.columns and vim.api.nvim_win_get_position(lw)[1] > 0, vim.api.nvim_win_get_width(lw) .. "/" .. vim.o.columns)
vim.api.nvim_set_current_win(pw); vim.fn.search("db ("); vim.api.nvim_feedkeys("l", "x", false)
check("l again focuses the same split", vim.api.nvim_get_current_win() == lw)
vim.api.nvim_feedkeys("q", "x", false); vim.wait(100)
check("q closes the logs split", not vim.api.nvim_buf_is_valid(lb) and not vim.api.nvim_win_is_valid(lw))
vim.api.nvim_set_current_win(pw)
vim.api.nvim_win_set_cursor(pw, { tree.FIRST_LINE, 0 }); notes = {}
vim.api.nvim_feedkeys("l", "x", false)
check("l on header warns", last_note():find("no service", 1, true) ~= nil, last_note())

-- help float lists compose keymaps
vim.api.nvim_feedkeys("?", "x", false)
local help = require("docker.ui.help")
local hb = vim.api.nvim_get_current_buf()
local text = table.concat(vim.api.nvim_buf_get_lines(hb, 0, -1, false), "\n")
check("? shows compose keymaps", help.is_open() and text:find("docker compose up", 1, true) ~= nil)
vim.api.nvim_feedkeys("q", "x", false)
check("q closes help, back in panel", not help.is_open() and vim.api.nvim_get_current_win() == select(2, panel.handles()))
vim.api.nvim_feedkeys("q", "x", false); settle()
check("q closes panel", not panel.is_open())

vim.notify = orig_notify
vim.fn.delete(dir, "rf")
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
