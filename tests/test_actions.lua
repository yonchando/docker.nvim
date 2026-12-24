local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local actions = require("docker.actions")
local spinner = require("docker.ui.spinner")
local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local CONTAINERS = {
    { ID = "aaa111", Names = "web", State = "running", Status = "Up 1 hour" },
    { ID = "bbb222", Names = "db", State = "exited", Status = "Exited (0)" },
}
local acts, lists, delay, fail_next = {}, {}, 0, nil
local acts_opts
cli.run = function(args, cb, opts)
    local verb = args[1]
    local list = ({ ps = true, images = true, volume = true, network = true, inspect = true })[verb] and args[2] ~= "prune"
    table.insert(list and lists or acts, table.concat(args, " "))
    if not list then acts_opts = opts end
    local result
    if verb == "ps" then result = { ok = true, items = vim.deepcopy(CONTAINERS) }
    elseif verb == "inspect" then result = { ok = true, items = { { Config = { Image = "nginx" } } } }
    elseif list then result = { ok = true, items = {} }
    elseif fail_next then result = { ok = false, items = {}, err = fail_next }; fail_next = nil
    elseif args[2] == "prune" then result = { ok = true, items = {}, stdout = "Deleted: x\nTotal reclaimed space: 1.5MB\n" }
    else result = { ok = true, items = {} } end
    vim.defer_fn(function() cb(result) end, list and 0 or delay)
    return { kill = function() end }
end
local notes = {}
vim.notify = function(m, l) table.insert(notes, { m, l }) end
local answer = 1
vim.fn.confirm = function(prompt) table.insert(notes, { "CONFIRM " .. prompt }); return answer end

local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(pat) for i, l in ipairs(lines()) do if l:find(pat, 1, true) then return i end end end
local function press(key, r)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    if r then vim.api.nvim_win_set_cursor(w, { r, 0 }) end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
local function idle() vim.wait(3000, function() return spinner.count() == 0 end, 5) end

vim.cmd("Docker"); idle()
press("<CR>", row("Containers")); idle()
local function act(key, name) acts, lists, notes = {}, {}, {}; press(key, row(name)); idle() end

act("s", "db"); check("s -> start <ID>", vim.deep_equal(acts, { "start bbb222" }), vim.inspect(acts))
check("  then ps reloads", vim.tbl_contains(lists, "ps -a --format {{json .}}"), vim.inspect(lists))
local clines = require("docker.ui.console").lines()
check("  start logged to console", require("docker.ui.console").is_open() and clines[1].text:find("$ docker start db", 1, true) and clines[#clines].text == "✓ done", vim.inspect(clines))
check("  start streams output", acts_opts and acts_opts.on_output ~= nil)
check("  notifies started", notes[1] and notes[1][1] == "docker.nvim: started db" and notes[1][2] == vim.log.levels.INFO, vim.inspect(notes))
local nlines = #require("docker.ui.console").lines()
act("s", "web"); check("s on running -> nothing runs", #acts == 0 and #require("docker.ui.console").lines() == nlines, vim.inspect(acts))
check("  notifies already running", notes[1] and notes[1][1] == "docker.nvim: web is already running" and notes[1][2] == vim.log.levels.INFO, vim.inspect(notes))
act("x", "web"); check("x -> stop", vim.deep_equal(acts, { "stop aaa111" }), vim.inspect(acts))
act("r", "web"); check("r -> restart", vim.deep_equal(acts, { "restart aaa111" }), vim.inspect(acts))

answer = 1; act("d", "db")
check("d exited + Yes -> rm <ID>", vim.deep_equal(acts, { "rm bbb222" }) and notes[1][1] == "CONFIRM Remove container db?", vim.inspect({ acts, notes[1] }))
check("  rm also reloads images", vim.tbl_contains(lists, "images --format {{json .}}"), vim.inspect(lists))
answer = 2; act("d", "db"); check("d + No -> nothing", #acts == 0)
answer = 1; act("d", "web")
check("d running -> force prompt + rm -f", vim.deep_equal(acts, { "rm -f aaa111" }) and notes[1][1]:find("is running. Stop and remove it?", 1, true) ~= nil, vim.inspect({ acts, notes[1] }))

-- on a detail line of a container
press("<CR>", row("web")); idle()
act("x", "Image: nginx"); check("action from a detail line targets its container", vim.deep_equal(acts, { "stop aaa111" }), vim.inspect(acts))

-- off a container
act("s", "Images"); check("not on a container -> warn, nothing run", #acts == 0 and notes[1] and notes[1][1] == "docker.nvim: no container under the cursor" and notes[1][2] == vim.log.levels.WARN, vim.inspect(notes))

-- busy guard + spinner on the container line
delay = 400; acts = {}
press("x", row("web"))
local r = row("web")
check("spinner on container line during action", lines()[r]:match(" [^%w%s%(%)]+$") ~= nil and actions.is_busy("aaa111"), vim.inspect(lines()[r]))
press("x", row("web")); press("r", row("web"))
check("second action while busy is ignored", vim.deep_equal(acts, { "stop aaa111" }), vim.inspect(acts))
idle(); vim.wait(100)
check("spinner gone after", lines()[row("web")]:match("%)$") ~= nil and not actions.is_busy("aaa111"), vim.inspect(lines()[row("web")]))

-- close + reopen while an action runs: the spinner comes back, then clears and ps reloads
acts, lists = {}, {}
press("x", row("web"))
vim.cmd("Docker"); check("panel closed mid-action", not panel.is_open() and actions.is_busy("aaa111"))
vim.cmd("Docker"); vim.wait(50)
check("reopen restores the action spinner", tree.is_loading("section:containers:aaa111"), vim.inspect(actions.busy_nodes()))
lists = {}
vim.wait(1000, function() return not actions.is_busy("aaa111") end, 10); vim.wait(50)
check("spinner cleared after reopen", not tree.is_loading("section:containers:aaa111"))
check("  and ps reloaded", vim.tbl_contains(lists, "ps -a --format {{json .}}"), vim.inspect(lists))
delay = 0

-- error
fail_next = "Error response from daemon: boom"; act("s", "db")
check("error notified at ERROR", notes[1] and notes[1][1] == "docker.nvim: start db failed: Error response from daemon: boom" and notes[1][2] == vim.log.levels.ERROR, vim.inspect(notes))

-- prune (p) on the section under the cursor. web is expanded, so its Volumes/Networks
-- groups come first: the section headers are the last match.
local function last_row(pat) local f; for i, l in ipairs(lines()) do if l:find(pat, 1, true) then f = i end end; return f end
local function pact(name) acts, lists, notes = {}, {}, {}; press("p", last_row(name)); idle() end
answer = 1; act("p", "Containers")
check("p on Containers -> container prune -f", vim.deep_equal(acts, { "container prune -f" }) and notes[1][1] == "CONFIRM Remove all unused containers (docker container prune)?", vim.inspect({ acts, notes[1] }))
check("  reloads containers + images", vim.tbl_contains(lists, "ps -a --format {{json .}}") and vim.tbl_contains(lists, "images --format {{json .}}"), vim.inspect(lists))
check("  notifies reclaimed space", notes[2] and notes[2][1] == "docker.nvim: pruned unused containers (reclaimed 1.5MB)" and notes[2][2] == vim.log.levels.INFO, vim.inspect(notes))
local cl = require("docker.ui.console").lines()
local logged = false
for _, l in ipairs(cl) do if l.text:find("$ docker container prune", 1, true) then logged = true end end
check("  logged to console", logged, vim.inspect(cl))
act("p", "db"); check("p on a container line -> container prune", vim.deep_equal(acts, { "container prune -f" }), vim.inspect(acts))
act("p", "Images"); check("p on Images -> image prune -f", vim.deep_equal(acts, { "image prune -f" }) and vim.tbl_contains(lists, "images --format {{json .}}"), vim.inspect({ acts, lists }))
pact("Volumes"); check("p on Volumes -> volume prune -f", vim.deep_equal(acts, { "volume prune -f" }) and vim.tbl_contains(lists, "volume ls --format {{json .}}"), vim.inspect({ acts, lists }))
pact("Networks"); check("p on Networks -> network prune -f", vim.deep_equal(acts, { "network prune -f" }) and vim.tbl_contains(lists, "network ls --format {{json .}}"), vim.inspect({ acts, lists }))
answer = 2; pact("Volumes"); check("p + No -> nothing", #acts == 0); answer = 1
act("p", "Docker"); check("p on the title -> warn, nothing", #acts == 0 and notes[1] and notes[1][1] == "docker.nvim: no section under the cursor" and notes[1][2] == vim.log.levels.WARN, vim.inspect(notes))
delay = 300; acts = {}
press("p", last_row("Networks")); press("p", last_row("Networks"))
check("second prune while busy is ignored", vim.deep_equal(acts, { "network prune -f" }), vim.inspect(acts))
check("  spinner on the header", tree.is_loading("section:networks"))
idle(); vim.wait(400, function() return not actions.is_busy("prune:networks") end, 10); idle(); delay = 0
check("  spinner gone after", not tree.is_loading("section:networks"))

-- help lists the keys
press("?", row("web"))
local help = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"); vim.api.nvim_feedkeys("q", "x", false)
local all = true
for _, d in ipairs({ "Start container", "Stop container", "Restart container", "Remove container", "Container logs", "Prune section", "Shell in container" }) do
    if not help:find(d, 1, true) then all = false end
end
check("? help lists the 7 action keys", all, help)

-- logs, with a fake command
actions._logs_cmd = function() return { "sh", "-c", "echo hello-logs; sleep 30" } end
vim.cmd("wincmd t") -- editor window
local editor = vim.api.nvim_get_current_win()
press("l", row("web"))
local lw = vim.api.nvim_get_current_win()
local lb = vim.api.nvim_get_current_buf()
vim.wait(2000, function() return table.concat(vim.api.nvim_buf_get_lines(lb, 0, -1, false), "\n"):find("hello-logs", 1, true) ~= nil end)
local _, pw = panel.handles()
check("logs split is a new window, not the panel", lw ~= pw and lw ~= editor and vim.api.nvim_win_get_config(lw).relative == "")
check("logs height = config (15)", vim.api.nvim_win_get_height(lw) == 15, tostring(vim.api.nvim_win_get_height(lw)))
check("logs split spans the full editor width at the bottom", vim.api.nvim_win_get_position(lw)[2] == 0 and vim.api.nvim_win_get_width(lw) == vim.o.columns and vim.api.nvim_win_get_position(lw)[1] > 0 and vim.api.nvim_win_get_position(lw)[1] > vim.api.nvim_win_get_position(editor)[1], vim.api.nvim_win_get_width(lw) .. "/" .. vim.o.columns)
check("logs shows output", table.concat(vim.api.nvim_buf_get_lines(lb, 0, -1, false), "\n"):find("hello-logs", 1, true) ~= nil)
check("buffer name + filetype", vim.api.nvim_buf_get_name(lb):find("docker-logs://web", 1, true) ~= nil and vim.bo[lb].filetype == "docker-logs" and vim.bo[lb].buftype == "terminal")
local job = vim.b[lb].terminal_job_id
press("l", row("web"))
check("l again focuses the same window", vim.api.nvim_get_current_win() == lw and #vim.tbl_filter(function(w) return vim.api.nvim_win_get_buf(w) == lb end, vim.api.nvim_list_wins()) == 1)
vim.api.nvim_set_current_win(lw); vim.cmd("stopinsert")
vim.api.nvim_feedkeys("q", "x", false); vim.wait(100)
check("q closes logs, job stopped", not vim.api.nvim_buf_is_valid(lb) and not vim.api.nvim_win_is_valid(lw) and vim.fn.jobwait({ job }, 0)[1] ~= -1, tostring(vim.fn.jobwait({ job }, 0)[1]))
check("panel still open", panel.is_open())

-- shell, with a fake command
check("shell command = docker exec -it <ID> sh", vim.deep_equal(actions._shell_cmd("aaa111"), { "docker", "exec", "-it", "aaa111", "sh" }))
local function text(b) return table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n") end
local function gone(b) vim.wait(3000, function() return not vim.api.nvim_buf_is_valid(b) end, 10); return not vim.api.nvim_buf_is_valid(b) end
local shell_ids = {}
local function shells() return #vim.tbl_filter(function(b) return vim.api.nvim_buf_get_name(b):find("docker-shell://", 1, true) ~= nil end, vim.api.nvim_list_bufs()) end
actions._shell_cmd = function(id) table.insert(shell_ids, id); return { "sh", "-c", "echo ready; read x; echo got-$x; read y; exit 3" } end
notes = {}
local nwins = #vim.api.nvim_list_wins()
press("T", row("db"))
check("T on a stopped container only warns", #shell_ids == 0 and #vim.api.nvim_list_wins() == nwins and notes[1] and notes[1][1]:find("db is not running", 1, true) ~= nil and notes[1][2] == vim.log.levels.WARN, vim.inspect(notes))
notes = {}
press("T", row("Images"))
check("T off a container warns", #shell_ids == 0 and notes[1] and notes[1][1]:find("no container", 1, true) ~= nil, vim.inspect(notes))
press("T", row("web"))
local sw, sb = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
vim.wait(2000, function() return text(sb):find("ready", 1, true) ~= nil end)
check("T opens a terminal for the container", vim.deep_equal(shell_ids, { "aaa111" }) and vim.api.nvim_buf_get_name(sb) == "docker-shell://web" and vim.bo[sb].filetype == "docker-shell" and vim.bo[sb].buftype == "terminal")
check("  full-width bottom split, height 15", vim.api.nvim_win_get_width(sw) == vim.o.columns and vim.api.nvim_win_get_height(sw) == 15)
press("T", row("web"))
check("T again focuses the same shell", vim.api.nvim_get_current_win() == sw and vim.api.nvim_get_current_buf() == sb and shells() == 1)
vim.cmd("tabnew")
actions.target = (function(orig) return function() actions.target = orig; return { id = "aaa111", name = "web", state = "running" } end end)(actions.target)
actions.shell()
check("T from another tab jumps to the live shell", vim.api.nvim_get_current_win() == sw and vim.api.nvim_get_current_buf() == sb and shells() == 1)
vim.cmd("tabonly")
vim.fn.chansend(vim.b[sb].terminal_job_id, "hi\n")
vim.wait(2000, function() return text(sb):find("got-hi", 1, true) ~= nil end)
check("shell receives input", text(sb):find("got-hi", 1, true) ~= nil)
vim.wait(1100) -- past the "could not start" window
vim.fn.chansend(vim.b[sb].terminal_job_id, "\n")
check("exit closes the split, even with status 3", gone(sb) and not vim.api.nvim_win_is_valid(sw))

actions._shell_cmd = function() return { "sh", "-c", "echo no-such-sh; exit 127" } end
press("T", row("web"))
local eb = vim.api.nvim_get_current_buf()
local ejob = vim.b[eb].terminal_job_id
vim.fn.jobwait({ ejob }, 2000); vim.wait(100)
check("failed start keeps the split with its error", vim.api.nvim_buf_is_valid(eb) and text(eb):find("no-such-sh", 1, true) ~= nil)
actions._shell_cmd = function() return { "sh", "-c", "trap '' INT; sleep 30" } end -- ignores Ctrl-C/Ctrl-D
press("T", row("web"))
local nb = vim.api.nvim_get_current_buf()
check("T again replaces the failed one", nb ~= eb and not vim.api.nvim_buf_is_valid(eb))
local njob = vim.b[nb].terminal_job_id
vim.cmd("stopinsert"); vim.api.nvim_feedkeys("q", "x", false)
check("q closes a shell that will not exit, job stopped", gone(nb) and vim.fn.jobwait({ njob }, 0)[1] ~= -1)
-- A name that is a prefix of an open one must not focus that one.
actions.open_logs("docker-logs://api-1", { "sleep", "30" }, "api-1")
local api1 = vim.api.nvim_get_current_buf()
actions.open_logs("docker-logs://api", { "sleep", "30" }, "api")
check("api does not reuse the split of api-1", vim.api.nvim_get_current_buf() ~= api1 and vim.api.nvim_buf_is_valid(api1))

-- config
local c = require("docker.config")
check("logs.height=0 -> default", #c.setup({ logs = { height = 0 } }) == 1 and c.options.logs.height == 15)
check("logs.tail=-1 -> default", #c.setup({ logs = { tail = -1 } }) == 1 and c.options.logs.tail == 200)
check("logs.tail=0 valid", #c.setup({ logs = { tail = 0 } }) == 0)
check("shell.height=0 -> default", #c.setup({ shell = { height = 0 } }) == 1 and c.options.shell.height == 15)
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
