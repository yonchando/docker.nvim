local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local spinner = require("docker.ui.spinner")
local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local calls = {}
local real_run = cli.run
local function spy() cli.run = function(args, ...) table.insert(calls, args[1]); return real_run(args, ...) end end
spy()
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function top(name) for i, l in ipairs(lines()) do if l:match("^%S+ " .. name) then return i, l end end end
local function idle() vim.wait(15000, function() return spinner.count() == 0 end, 10) end
local function count(args)
    local n = 0
    for _ in vim.system(vim.list_extend({ "docker" }, args), { text = true }):wait().stdout:gmatch("[^\n]+") do n = n + 1 end
    return n
end
local want = { Containers = count({ "ps", "-aq" }), Images = count({ "images", "-q" }), Volumes = count({ "volume", "ls", "-q" }), Networks = count({ "network", "ls", "-q" }) }

-- defaults: load on open
vim.cmd("Docker")
local first = vim.deepcopy(calls); table.sort(first)
check("open runs ps/images/volume/network", vim.deep_equal(first, { "images", "network", "ps", "volume" }), vim.inspect(first))
idle()
for name, n in pairs(want) do
    local _, l = top(name)
    check(name .. " collapsed with count", l == "▸ " .. name .. " (" .. n .. ")", vim.inspect(l))
end

-- reuse window
calls = {}
vim.cmd("Docker"); vim.cmd("Docker"); idle()
check("reopen within reuse_seconds: no docker calls", #calls == 0, vim.inspect(calls))
vim.cmd("Docker"); require("docker").setup({ reuse_seconds = 0 }); calls = {}
vim.cmd("Docker")
check("reuse_seconds = 0: reopen reloads all 4", #calls == 4, vim.inspect(calls))
local _, l = top("Images")
check("cached count stays while refreshing (+spinner)", l:match("^▸ Images %(%d+%) %S+$") ~= nil, vim.inspect(l))
idle()

-- load_on_open = false
vim.cmd("Docker"); tree.clear_cache(); require("docker").setup({ load_on_open = false }); calls = {}
vim.cmd("Docker")
check("load_on_open=false: no calls on open", #calls == 0 and top("Images") and select(2, top("Images")) == "▸ Images")
local r = top("Images"); local _, w = panel.handles(); vim.api.nvim_set_current_win(w); vim.api.nvim_win_set_cursor(w, { r, 0 })
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false); idle()
check("load_on_open=false: expand loads 1", vim.deep_equal(calls, { "images" }), vim.inspect(calls))

-- no docker: nothing spawned, headers show (error)
vim.cmd("Docker"); tree.clear_cache(); require("docker").setup({})
local spawned = 0
local real_system = vim.system
vim.system = function(...) spawned = spawned + 1; return real_system(...) end
local path = vim.env.PATH; vim.env.PATH = "/nonexistent"
panel.open(); idle(); vim.wait(100) -- bypass :Docker's PATH check: exercises cli.run's own
vim.env.PATH = path; vim.system = real_system
check("no docker: no process spawned", spawned == 0, "spawned=" .. spawned)
local errs = 0
for name in pairs(want) do local _, h = top(name); if h:find(" " .. name .. " %(error%)$") then errs = errs + 1 end end
check("no docker: all 4 headers show (error)", errs == 4, vim.inspect(lines()))
r = top("Containers"); vim.api.nvim_set_current_win(select(2, panel.handles())); vim.api.nvim_win_set_cursor(0, { r, 0 })
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
check("expand shows the message", vim.startswith(lines()[r + 1] or "", "    docker executable not found on PATH"), vim.inspect(lines()[r + 1]))
panel.close()

-- render coalescing: 4 slow fake loads
tree.clear_cache()
cli.run = function(_, cb)
    local t = vim.defer_fn(function() cb({ ok = true, items = {} }) end, 1000)
    return { kill = function() pcall(t.stop, t) end }
end
local nui_tree = require("nui.tree")
local renders = 0
local real_render = nui_tree.render
nui_tree.render = function(self, ...) renders = renders + 1; return real_render(self, ...) end
vim.cmd("Docker"); vim.wait(50)
renders = 0
vim.wait(500)
nui_tree.render = real_render
check("4 spinners -> <= 8 renders in 500ms", renders <= 8, "renders=" .. renders)
local frames = {}
for name in pairs(want) do local _, h = top(name); frames[#frames + 1] = h:match(" (%S+)$") end
check("spinners in sync (same frame)", #frames == 4 and frames[1] == frames[2] and frames[2] == frames[3] and frames[3] == frames[4], vim.inspect(frames))
vim.wait(1200); vim.cmd("Docker"); spy()

-- validation
local c = require("docker.config")
vim.notify = function() end
check("load_on_open='yes' -> default", #c.setup({ load_on_open = "yes" }) == 1 and c.options.load_on_open == true)
check("reuse_seconds=-1 -> default", #c.setup({ reuse_seconds = -1 }) == 1 and c.options.reuse_seconds == 10)
check("reuse_seconds=1.5 -> default", #c.setup({ reuse_seconds = 1.5 }) == 1 and c.options.reuse_seconds == 10)
check("reuse_seconds=0 valid", #c.setup({ reuse_seconds = 0 }) == 0 and c.options.reuse_seconds == 0)
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
