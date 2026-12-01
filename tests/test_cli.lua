local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local function run(args, opts)
    local res, fast
    local t0 = vim.uv.hrtime()
    cli.run(args, function(r) res = r; fast = vim.in_fast_event() end, opts)
    local returned_ms = (vim.uv.hrtime() - t0) / 1e6
    vim.wait(15000, function() return res ~= nil end, 10)
    return res, fast, returned_ms
end

for _, spec in ipairs(require("docker.sections").ordered()) do
    local r, fast, ms = run(spec.args)
    local sample = r.items[1] and spec.format_item(r.items[1]) or "(none)"
    check(spec.id .. ": ok, parsed " .. #r.items .. " items", r.ok and type(r.items) == "table", "e.g. " .. sample)
end
local r, fast, ms = run({ "network", "ls", "--format", "{{json .}}" })
check("callback on main loop (not fast event)", fast == false)
check("run() returns without blocking", ms < 50, string.format("%.1fms", ms))
check("networks include bridge", vim.iter(r.items):any(function(i) return i.Name == "bridge" end))

local ri = run({ "network", "inspect", "bridge" }, { parse = "json" })
check("parse=json (inspect) -> array", ri.ok and #ri.items == 1 and ri.items[1].Name == "bridge" and type(ri.items[1].IPAM) == "table")
local rr = run({ "version", "--format", "{{.Server.Version}}" }, { parse = "raw" })
check("parse=raw keeps stdout", rr.ok and #rr.items == 0 and vim.trim(rr.stdout) ~= "", vim.trim(rr.stdout or ""))

local rb = run({ "no-such-subcommand" })
check("bad subcommand -> error", not rb.ok and rb.code ~= 0 and rb.err ~= "", vim.inspect(rb.err))
local rn = run({ "inspect", "no-such-container-xyz" }, { parse = "json" })
check("missing object -> one-line error", not rn.ok and not rn.err:find("\n"), vim.inspect(rn.err))

vim.env.DOCKER_HOST = "unix://" .. vim.fn.tempname() .. ".sock"
local rd = run({ "ps", "--format", "{{json .}}" })
check("daemon down -> friendly error", not rd.ok and rd.err == "Docker daemon is not running", vim.inspect(rd.err))
vim.env.DOCKER_HOST = nil

local rt = run({ "events" }, { timeout = 300 })
check("timeout -> error", not rt.ok and rt.err == "docker timed out after 0.3s", vim.inspect(rt.err))

local rk, done
local job = cli.run({ "events" }, function(x) rk = x end)
vim.wait(200); job:kill(15)
vim.wait(3000, function() return rk ~= nil end)
check("killed job -> error, not ok", rk and not rk.ok and rk.err:find("stopped") ~= nil, vim.inspect(rk and rk.err))

local path = vim.env.PATH; vim.env.PATH = "/nonexistent"
local rm, _, rm_ms = run({ "ps" })
vim.env.PATH = path
check("docker missing -> error, still async", not rm.ok and rm.missing and vim.startswith(rm.err, "docker executable not found on PATH"), vim.inspect(rm.err))

local g = cli._to_result({ code = 0, signal = 0, stdout = '{"a":1}\nnot json\n', stderr = "" }, "lines")
check("bad JSON line -> error with line number", not g.ok and g.err == "could not parse docker output (line 2)", vim.inspect(g.err))
local e = cli._to_result({ code = 0, signal = 0, stdout = "\n\n", stderr = "" }, "lines")
check("empty output -> ok, 0 items", e.ok and #e.items == 0)
local n = cli._to_result({ code = 0, signal = 0, stdout = '{"Labels":null,"Name":"x"}\n', stderr = "" }, "lines")
check("JSON null -> nil (not vim.NIL)", n.ok and n.items[1].Labels == nil and n.items[1].Name == "x")
local p = cli._to_result({ code = 1, signal = 0, stdout = "", stderr = "permission denied while trying to connect to the Docker daemon socket at unix:///var/run/docker.sock: ..." }, "lines")
check("socket permission -> friendly error", p.err:find("docker group") ~= nil, vim.inspect(p.err))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
