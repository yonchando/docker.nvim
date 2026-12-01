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
    elseif verb == "up" then
        result = up_result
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
check("status reloaded after up", vim.tbl_contains(vim.tbl_map(function(c) return c.args[3] end, calls), "ps") and table.concat(lines(), "\n"):find("db (Up 1 second)", 1, true) ~= nil)
up_result = { ok = false, err = "pull access denied" }
vim.fn.search("web ("); vim.api.nvim_feedkeys("s", "x", false); settle()
check("up failure notifies error", notes[#notes].level == vim.log.levels.ERROR and last_note():find("pull access denied", 1, true) ~= nil, last_note())

-- R refresh reloads services + status
calls = {}
vim.api.nvim_feedkeys("R", "x", false); settle()
local verbs = vim.tbl_map(function(c) return c.args[3] end, calls)
check("R reloads config + ps", vim.tbl_contains(verbs, "config") and vim.tbl_contains(verbs, "ps"))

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
