-- Visual-range container actions: s/x/r/d on every container in a selection.
local panel = require("docker.ui.panel")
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
    { ID = "ccc333", Names = "cache", State = "exited", Status = "Exited (1)" },
}
local acts, lists, fail_id = {}, {}, nil
cli.run = function(args, cb)
    local verb = args[1]
    local list = ({ ps = true, images = true, volume = true, network = true, inspect = true })[verb] and args[2] ~= "prune"
    table.insert(list and lists or acts, table.concat(args, " "))
    local result
    if verb == "ps" then result = { ok = true, items = vim.deepcopy(CONTAINERS) }
    elseif verb == "inspect" then result = { ok = true, items = { { Config = { Image = "nginx" } } } }
    elseif not list and fail_id and args[#args] == fail_id then result = { ok = false, items = {}, err = "boom" }
    else result = { ok = true, items = {} } end
    vim.defer_fn(function() cb(result) end, list and 0 or 20)
    return { kill = function() end }
end
local notes = {}
vim.notify = function(m, l) table.insert(notes, { m, l }) end
local answer = 1
vim.fn.confirm = function(prompt) table.insert(notes, { "CONFIRM " .. prompt }); return answer end

local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(pat) for i, l in ipairs(lines()) do if l:find(pat, 1, true) then return i end end end
local function feed(keys) vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false) end
local function idle()
    vim.wait(3000, function() return spinner.count() == 0 and #actions.busy_nodes() == 0 end, 5)
    vim.wait(30)
end
---Select rows from..to linewise and press key.
local function vact(key, from, to)
    acts, lists, notes = {}, {}, {}
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    vim.api.nvim_win_set_cursor(w, { from, 0 })
    feed("V" .. (to > from and ((to - from) .. "j") or "") .. key)
    idle()
end
local function count(list, s) local n = 0; for _, v in ipairs(list) do if v == s then n = n + 1 end end; return n end
local PS = "ps -a --format {{json .}}"

vim.cmd("Docker"); idle()
local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
vim.api.nvim_win_set_cursor(w, { row("Containers"), 0 }); feed("<CR>"); idle()

vact("s", row("web"), row("cache"))
check("V + s starts the stopped ones", vim.deep_equal(acts, { "start bbb222", "start ccc333" }), vim.inspect(acts))
check("  back in normal mode", vim.fn.mode() == "n", vim.fn.mode())
check("  one 'already running' + one 'started' INFO", #notes == 2 and notes[1][1] == "docker.nvim: web is already running"
    and notes[2][1] == "docker.nvim: started db, cache" and notes[2][2] == vim.log.levels.INFO, vim.inspect(notes))
check("  ps reloaded once", count(lists, PS) == 1, vim.inspect(lists))
local cl = require("docker.ui.console").lines()
local n = 0
for _, l in ipairs(cl) do if l.text:find("$ docker start", 1, true) then n = n + 1 end end
check("  one console task per container", n == 2, vim.inspect(cl))

vact("x", row("web"), row("cache"))
check("V + x stops all", vim.deep_equal(acts, { "stop aaa111", "stop bbb222", "stop ccc333" }), vim.inspect(acts))
check("  one INFO", #notes == 1 and notes[1][1] == "docker.nvim: stopped web, db, cache", vim.inspect(notes))
vact("r", row("db"), row("cache"))
check("V + r restarts the selection only", vim.deep_equal(acts, { "restart bbb222", "restart ccc333" }), vim.inspect(acts))

-- selection starting on the header: headers are skipped
vact("x", row("Containers"), row("db"))
check("header in selection is ignored", vim.deep_equal(acts, { "stop aaa111", "stop bbb222" }), vim.inspect(acts))

-- an error is reported on its own, successes still summarised, one reload
fail_id = "bbb222"
vact("x", row("web"), row("cache"))
fail_id = nil
check("error per container + summary of the rest", #notes == 2 and notes[1][1] == "docker.nvim: stop db failed: boom"
    and notes[1][2] == vim.log.levels.ERROR and notes[2][1] == "docker.nvim: stopped web, cache", vim.inspect(notes))
check("  ps reloaded once", count(lists, PS) == 1, vim.inspect(lists))

-- d: one confirm for everything
answer = 2; vact("d", row("web"), row("cache"))
check("V + d + No -> nothing", #acts == 0 and #notes == 1, vim.inspect({ acts, notes }))
check("  one confirm listing all, mentions running", notes[1] and notes[1][1] == "CONFIRM Remove 3 containers (web, db, cache)? 1 running will be stopped (rm -f).", vim.inspect(notes))
answer = 1; vact("d", row("web"), row("cache"))
check("V + d + Yes -> rm -f running, rm others", vim.deep_equal(acts, { "rm -f aaa111", "rm bbb222", "rm ccc333" }), vim.inspect(acts))
check("  reloads containers + images once", count(lists, PS) == 1 and count(lists, "images --format {{json .}}") == 1, vim.inspect(lists))
check("  one INFO", notes[2] and notes[2][1] == "docker.nvim: removed web, db, cache", vim.inspect(notes))

-- detail lines of an expanded container count once
local _, w2 = panel.handles(); vim.api.nvim_set_current_win(w2)
vim.api.nvim_win_set_cursor(w2, { row("web"), 0 }); feed("<CR>"); idle()
vact("x", row("web"), row("db"))
check("container + its detail lines -> once", vim.deep_equal(acts, { "stop aaa111", "stop bbb222" }), vim.inspect(acts))
vact("x", row("Image: nginx"), row("Image: nginx"))
check("selection on a detail line only -> its container", vim.deep_equal(acts, { "stop aaa111" }), vim.inspect(acts))

-- no container in the selection
vact("s", row("Images"), row("Networks"))
check("no container selected -> warn, nothing", #acts == 0 and notes[1] and notes[1][1] == "docker.nvim: no container in the selection"
    and notes[1][2] == vim.log.levels.WARN, vim.inspect(notes))

-- single container via V behaves like normal mode
vact("s", row("db"), row("db"))
check("V on one line -> same message as normal mode", vim.deep_equal(acts, { "start bbb222" }) and notes[1][1] == "docker.nvim: started db", vim.inspect({ acts, notes }))

-- l and p are not mapped in visual mode
local xmaps = {}
for _, m in ipairs(vim.api.nvim_buf_get_keymap((panel.handles()), "x")) do xmaps[m.lhs] = true end
check("visual maps: s x r d only", xmaps.s and xmaps.x and xmaps.r and xmaps.d and not xmaps.l and not xmaps.p, vim.inspect(vim.tbl_keys(xmaps)))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
