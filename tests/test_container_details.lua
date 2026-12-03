local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local inspect = require("docker.inspect")
local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local spinner = require("docker.ui.spinner")
local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local eq = vim.deep_equal

-- unit: parse (shapes copied from real inspect output)
local otel = inspect.parse({
    NetworkSettings = { Ports = { ["4317/tcp"] = { { HostIp = "0.0.0.0", HostPort = "4317" }, { HostIp = "::", HostPort = "4317" } },
        ["4318/tcp"] = { { HostIp = "0.0.0.0", HostPort = "4318" }, { HostIp = "::", HostPort = "4318" } } },
        Networks = { dev = { IPAddress = "172.19.0.5" } } },
    HostConfig = { PortBindings = { ["4317/tcp"] = { { HostIp = "", HostPort = "4317" } } } },
    Config = { ExposedPorts = { ["4317/tcp"] = {}, ["4318/tcp"] = {}, ["55679/tcp"] = {} }, Env = { "A=1", "PATH=/bin" } },
    Mounts = { { Type = "bind", Source = [[D:\CODE\certs]], Destination = "/certs", RW = false } },
})
check("otel ports (dedupe ::, exposed-only)", eq(otel.ports, { "4317 → 4317/tcp", "4318 → 4318/tcp", "55679/tcp (not published)" }), vim.inspect(otel.ports))
check("otel networks with ip", eq(otel.networks, { "dev  172.19.0.5" }))
check("bind mount ro", eq(otel.volumes, { [[D:\CODE\certs → /certs (bind, ro)]] }), vim.inspect(otel.volumes))
check("env as-is", eq(otel.env, { "A=1", "PATH=/bin" }))
local pg = inspect.parse({
    NetworkSettings = { Ports = {}, Networks = { dev = { IPAddress = "" } } },
    HostConfig = { PortBindings = { ["5432/tcp"] = { { HostIp = "", HostPort = "5432" } } } },
    Config = { ExposedPorts = { ["5432/tcp"] = {} } },
    Mounts = { { Type = "volume", Name = "docker-env_pgsql", Source = "/var/lib/docker/volumes/docker-env_pgsql/_data", Destination = "/var/lib/postgresql", RW = true } },
})
check("stopped: ports from PortBindings", eq(pg.ports, { "5432 → 5432/tcp" }), vim.inspect(pg.ports))
check("stopped: network name only", eq(pg.networks, { "dev" }))
check("named volume by name", eq(pg.volumes, { "docker-env_pgsql → /var/lib/postgresql (volume, rw)" }))
local lo = inspect.parse({ NetworkSettings = { Ports = { ["5432/tcp"] = { { HostIp = "127.0.0.1", HostPort = "15432" } }, ["80/tcp"] = { { HostIp = "0.0.0.0", HostPort = "8080" } } } } })
check("specific host ip + numeric sort", eq(lo.ports, { "8080 → 80/tcp", "127.0.0.1:15432 → 5432/tcp" }), vim.inspect(lo.ports))
local empty = inspect.parse({})
check("empty inspect -> empty groups", eq(empty, { ports = {}, networks = {}, volumes = {}, env = {} }))

-- UI with real docker
local calls = {}
local real_run = cli.run
cli.run = function(args, ...) table.insert(calls, args[1]); return real_run(args, ...) end
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(pat, from) for i = from or 1, #lines() do if lines()[i]:find(pat, 1, true) then return i end end end
local function press(key, r)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    if r then vim.api.nvim_win_set_cursor(w, { r, 0 }) end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
local function idle() vim.wait(15000, function() return spinner.count() == 0 end, 10) end
local function strip(l) return (l:gsub(" [^%w%s%(%)]+$", "")) end

-- Pick a real container (running first) and derive every expectation from `docker inspect`.
local names = {}
for l in vim.system({ "docker", "ps", "-a", "--format", "{{.State}}\t{{.Names}}" }, { text = true }):wait().stdout:gmatch("[^\n]+") do
    local st, name = l:match("^(.-)\t(.*)$")
    table.insert(names, { state = st, name = name })
end
table.sort(names, function(a, b) return (a.state == "running") and b.state ~= "running" end)
if #names == 0 then
    print("PASS UI checks skipped: no containers")
    print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
    return
end
local target = names[1].name
local raw = vim.json.decode(vim.system({ "docker", "inspect", "--type", "container", target }, { text = true }):wait().stdout, { luanil = { object = true, array = true } })[1]
local want = inspect.parse(raw)
local cid = raw.Id:sub(1, 12)
print("  target container: " .. target .. " (" .. names[1].state .. ")")

-- the container's item line: "  ▸ <icon> <name> (<status>)"
local function crow() for i, l in ipairs(lines()) do if l:find(" " .. target .. " (", 1, true) then return i end end end
local function group_line(arrow, title, n) return "    " .. arrow .. " " .. title .. " (" .. n .. ")" end
local function first_or_none(list) return "        " .. (list[1] or "(none)") end

local n_ps = 0
for l in vim.system({ "docker", "ps", "-aq" }, { text = true }):wait().stdout:gmatch("%S+") do n_ps = n_ps + 1 end
vim.cmd("edit README.md"); vim.cmd("Docker")
press("<CR>", row("Containers")); idle()
check("header count", lines()[row("Containers")] == "▾ Containers (" .. n_ps .. ")", vim.inspect(lines()[row("Containers")]))
local rc = crow()
check("container line expandable", rc ~= nil and lines()[rc]:find("^  ▸ ") ~= nil, vim.inspect(rc and lines()[rc]))
calls = {}
press("<CR>", rc)
check("container spinner while inspecting", tree.is_loading("section:containers:" .. cid) and spinner.count() == 1)
idle()
-- Image line (when the container has one) comes first, then the groups.
if want.image then
    check("Image line first", lines()[rc + 1] == "      Image: " .. want.image, vim.inspect(lines()[rc + 1]))
    rc = rc + 1
end
local grp = { lines()[rc + 1], lines()[rc + 2], lines()[rc + 3], lines()[rc + 4] }
check("4 groups with counts", eq(grp, {
    group_line("▸", "Ports", #want.ports), group_line("▸", "Networks", #want.networks),
    group_line("▸", "Volumes", #want.volumes), group_line("▸", "Env", #want.env),
}), vim.inspect(grp))
check("one inspect call", eq(calls, { "inspect" }), vim.inspect(calls))
local ports_open = group_line("▾", "Ports", #want.ports)
press("<CR>", rc + 1)
check("Ports lines", lines()[rc + 2] == first_or_none(want.ports), vim.inspect(lines()[rc + 2]))
-- collapse/expand container keeps group expanded, no new inspect
local item = rc - (want.image and 1 or 0)
calls = {}
press("<CR>", item); press("<CR>", item)
check("container re-expand keeps Ports expanded, cached", lines()[rc + 1] == ports_open and #calls == 0, vim.inspect(lines()[rc + 1]))
vim.cmd("Docker"); vim.cmd("Docker"); idle()
item = crow(); rc = item + (want.image and 1 or 0)
check("close/reopen: details + group state restored, no docker calls", lines()[rc + 1] == ports_open and #calls == 0, vim.inspect(calls))
-- R on a detail line: only that container re-inspected
calls = {}
press("R", rc + 2)
check("R on detail line: spinner on container", tree.is_loading("section:containers:" .. cid))
check("old details visible while refreshing", lines()[rc + 1] == ports_open)
idle()
check("R on detail: one inspect, no ps; state kept", eq(calls, { "inspect" }) and lines()[rc + 1] == ports_open, vim.inspect(calls))
-- R on header: ps then auto re-inspect expanded containers
calls = {}
press("R", row("Containers")); idle()
item = crow(); rc = item + (want.image and 1 or 0)
check("R on Containers: ps + inspect of expanded container", eq(calls, { "ps", "inspect" }) and lines()[rc + 1] == ports_open, vim.inspect(calls))
-- Volumes and Networks lines match inspect (Ports is expanded above them)
local rv = row("Volumes (", rc); press("<CR>", rv)
check("Volumes lines", lines()[rv + 1] == first_or_none(want.volumes), vim.inspect(lines()[rv + 1]))
local rn = row("Networks (", rc); press("<CR>", rn)
check("Networks lines", lines()[rn + 1] == first_or_none(want.networks), vim.inspect(lines()[rn + 1]))
-- inspect error
cli.run = function(args, cb, opts)
    if args[1] == "inspect" then vim.schedule(function() cb({ ok = false, items = {}, err = "no such object: x" }) end); return nil end
    return real_run(args, cb, opts)
end
item = crow()
press("R", item); idle()
check("inspect error -> error child", lines()[item + 1] == "      no such object: x", vim.inspect(lines()[item + 1]))
cli.run = function(args, ...) table.insert(calls, args[1]); return real_run(args, ...) end
press("R", item + 1); idle()
check("R on error recovers", table.concat(lines(), "\n"):find("Ports (", 1, true) ~= nil)
-- empty group shows (none): stub an inspect result with no ports/env/...
cli.run = function(args, cb, opts)
    if args[1] == "inspect" then vim.schedule(function() cb({ ok = true, items = { { Config = { Env = {} } } } }) end); return nil end
    return real_run(args, cb, opts)
end
item = crow(); press("R", item); idle()
cli.run = function(args, ...) table.insert(calls, args[1]); return real_run(args, ...) end
local zero = row("Env (0)", item)
if zero and lines()[zero]:find("▸", 1, true) then press("<CR>", zero) end
check("empty group -> (none)", zero ~= nil and lines()[zero + 1] == "        (none)", vim.inspect(zero and lines()[zero + 1]))
-- close mid-inspect, reopen re-inspects the expanded container
item = crow(); press("R", item)
check("re-inspecting", spinner.count() >= 1 and tree.is_loading("section:containers:" .. cid))
vim.cmd("Docker"); vim.wait(300)
check("close mid-inspect: spinners stopped, no error", spinner.count() == 0 and not panel.is_open())
vim.cmd("Docker"); idle()
item = crow()
check("reopen: interrupted container re-inspected", table.concat(lines(), "\n", item):find("Ports (" .. #want.ports .. ")", 1, true) ~= nil)
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
