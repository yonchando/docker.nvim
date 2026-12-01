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

local n_ps = 0
for l in vim.system({ "docker", "ps", "-aq" }, { text = true }):wait().stdout:gmatch("%S+") do n_ps = n_ps + 1 end
vim.cmd("edit README.md"); vim.cmd("Docker")
press("<CR>", row("Containers")); idle()
check("header count", lines()[row("Containers")] == "▾ Containers (" .. n_ps .. ")", vim.inspect(lines()[row("Containers")]))
local rc = row("docker-env-otel-1")
check("container line expandable", lines()[rc]:find("^  ▸ ") ~= nil, vim.inspect(lines()[rc]))
calls = {}
press("<CR>", rc)
check("container spinner while inspecting", tree.is_loading(vim.iter(lines()):any(function() return true end) and "x" or "x") == false and spinner.count() == 1)
idle()
local function json(fmt) return vim.json.decode(vim.system({ "docker", "inspect", "--type", "container", "docker-env-otel-1", "--format", fmt }, { text = true }):wait().stdout) end
local n_env = #json("{{json .Config.Env}}")
local n_mounts = #json("{{json .Mounts}}")
check("Image line first", lines()[rc + 1] == "      Image: otel/opentelemetry-collector-contrib", vim.inspect(lines()[rc + 1]))
rc = rc + 1 -- groups start after the Image line
local grp = { lines()[rc + 1], lines()[rc + 2], lines()[rc + 3], lines()[rc + 4] }
check("4 groups with counts", grp[1] == "    ▸ Ports (3)" and grp[2] == "    ▸ Networks (1)" and grp[3] == "    ▸ Volumes (" .. n_mounts .. ")" and grp[4] == "    ▸ Env (" .. n_env .. ")", vim.inspect(grp))
check("one inspect call", eq(calls, { "inspect" }), vim.inspect(calls))
press("<CR>", rc + 1)
check("Ports lines", lines()[rc + 2] == "        4317 → 4317/tcp" and lines()[rc + 4] == "        55679/tcp (not published)", vim.inspect({ lines()[rc + 2], lines()[rc + 4] }))
-- collapse/expand container keeps group expanded, no new inspect
calls = {}
press("<CR>", rc - 1); press("<CR>", rc - 1)
check("container re-expand keeps Ports expanded, cached", lines()[rc + 1] == "    ▾ Ports (3)" and #calls == 0)
vim.cmd("Docker"); vim.cmd("Docker"); idle()
rc = row("docker-env-otel-1") + 1
check("close/reopen: details + group state restored, no docker calls", lines()[rc + 1] == "    ▾ Ports (3)" and #calls == 0, vim.inspect(calls))
-- R on a detail line: only that container re-inspected
calls = {}
press("R", rc + 2)
check("R on detail line: spinner on container", tree.is_loading("section:containers:" .. vim.trim(vim.system({ "docker", "ps", "-aqf", "name=^docker-env-otel-1$" }, { text = true }):wait().stdout)))
check("old details visible while refreshing", lines()[rc + 1] == "    ▾ Ports (3)")
idle()
check("R on detail: one inspect, no ps; state kept", eq(calls, { "inspect" }) and lines()[rc + 1] == "    ▾ Ports (3)", vim.inspect(calls))
-- R on header: ps then auto re-inspect expanded containers
calls = {}
press("R", row("Containers")); idle()
rc = row("docker-env-otel-1") + 1
check("R on Containers: ps + inspect of expanded container", eq(calls, { "ps", "inspect" }) and lines()[rc + 1] == "    ▾ Ports (3)", vim.inspect(calls))
-- pgsql (exited): empty-ish groups and named volume
local rp = row("docker-env-pgsql-1"); press("<CR>", rp); idle(); rp = rp + 1
press("<CR>", rp + 3) -- Volumes
check("pgsql volume shown by name", lines()[rp + 4] == "        docker-env_pgsql → /var/lib/postgresql (volume, rw)", vim.inspect(lines()[rp + 4]))
press("<CR>", rp + 2) -- Networks
check("stopped network name only", lines()[rp + 3] == "        dev", vim.inspect(lines()[rp + 3]))
-- inspect error
cli.run = function(args, cb, opts)
    if args[1] == "inspect" then vim.schedule(function() cb({ ok = false, items = {}, err = "no such object: x" }) end); return nil end
    return real_run(args, cb, opts)
end
press("R", rp - 1); idle()
check("inspect error -> error child", lines()[rp] == "      no such object: x", vim.inspect(lines()[rp + 1]))
cli.run = function(args, ...) table.insert(calls, args[1]); return real_run(args, ...) end
press("R", rp); idle()
check("R on error recovers", lines()[rp + 1]:find("Ports", 1, true) ~= nil, vim.inspect(lines()[rp + 1]))
-- empty group shows (none)
local re = row("Volumes", rc); press("<CR>", re)
-- otel volumes count could be >0; find a 0-count group instead
local zero; for i, l in ipairs(lines()) do if (l:match("^    ▸ %a+ %(0%)$") or l:match("^    ▾ %a+ %(0%)$")) then zero = i; break end end
if not zero then
    -- no real container has an empty group: re-inspect pgsql with a stub that has no env
    local prev = cli.run
    cli.run = function(args, cb, opts)
        if args[1] == "inspect" then vim.schedule(function() cb({ ok = true, items = { { Config = { Env = {} } } } }) end); return nil end
        return prev(args, cb, opts)
    end
    local rp2 = row("docker-env-pgsql-1"); press("R", rp2); idle(); cli.run = prev
    for i, l in ipairs(lines()) do if (l:match("^    ▸ %a+ %(0%)$") or l:match("^    ▾ %a+ %(0%)$")) then zero = i; break end end
end
press("<CR>", zero)
check("empty group -> (none)", lines()[zero + 1] == "        (none)", vim.inspect(lines()[zero + 1]))
-- close mid-inspect
local rj = row("docker-env-jaeger-1"); press("<CR>", rj)
check("jaeger inspecting", spinner.count() >= 1 and lines()[rj]:match(" [^%w%s%(%)]+$") ~= nil, vim.inspect(lines()[rj]))
vim.cmd("Docker"); vim.wait(300)
check("close mid-inspect: spinners stopped, no error", spinner.count() == 0 and not panel.is_open())
vim.cmd("Docker"); idle()
rj = row("docker-env-jaeger-1")
check("reopen: interrupted container re-inspected", lines()[rj + 2]:find("Ports", 1, true) ~= nil, vim.inspect(lines()[rj + 2]))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
