-- No docker / docker-compose on PATH: :Docker and :DockerCompose warn and open nothing.
-- vim.fn.executable and the `docker compose version` probe are stubbed (no docker needed).
local fails = 0
local function check(name, ok, extra)
    if not ok then fails = fails + 1 end
    print(string.format("%s %s%s", ok and "PASS" or "FAIL", name, extra and ("  " .. extra) or ""))
end

local notes = {}
local orig_notify = vim.notify
vim.notify = function(msg, level) table.insert(notes, { msg = msg, level = level }) end
local function last_note() return notes[#notes] and notes[#notes].msg or "" end
local function settle() vim.wait(200, function() return false end, 10) end

local present = {}
local real_executable = vim.fn.executable
vim.fn.executable = function(name) return present[name] and 1 or 0 end

local cli = require("docker.cli")
local compose_cmd = require("docker.compose.cmd")
local plugin = false
compose_cmd._has_plugin = function() return plugin end

-- cli.run with a custom command
local res
cli.run({ "version" }, function(r) res = r end, { cmd = { "nonexistent-xyz" } })
settle()
check("cli cmd option: missing exe named", res and res.missing and vim.startswith(res.err, "nonexistent-xyz executable not found on PATH"), res and res.err)

-- :Docker without docker
local panel = require("docker.ui.panel")
notes = {}
vim.cmd("Docker")
check(":Docker without docker opens no panel", not panel.is_open())
check(":Docker warns once", #notes == 1 and notes[1].level == vim.log.levels.WARN
    and last_note():find("docker executable not found on PATH", 1, true) ~= nil, last_note())

-- resolver order
compose_cmd.reset()
local cmd, reason = compose_cmd.resolve()
check("neither -> nil + reason", cmd == nil and reason:find("docker and docker-compose not found", 1, true) ~= nil, reason)
present["docker-compose"] = true
check("not-found is not cached; docker-compose fallback", vim.deep_equal(compose_cmd.resolve(), { "docker-compose" }))
compose_cmd.reset(); present.docker = true; plugin = false
check("docker without plugin -> docker-compose", vim.deep_equal(compose_cmd.resolve(), { "docker-compose" }))
compose_cmd.reset(); plugin = true
check("docker compose preferred", vim.deep_equal(compose_cmd.resolve(), { "docker", "compose" }))
check("name()", compose_cmd.name() == "docker compose")
compose_cmd.reset(); present["docker-compose"] = nil; plugin = false
_, reason = compose_cmd.resolve()
check("docker without any compose -> reason", reason:find("Docker Compose not found", 1, true) ~= nil, reason)

-- run() passes the resolved command to cli.run
compose_cmd.reset(); present["docker-compose"] = true; present.docker = nil
local real_run = cli.run
local seen
cli.run = function(args, cb, opts) seen = { args = args, opts = opts }; cb({ ok = true, items = {} }) end
compose_cmd.run({ "-f", "x.yml", "ps" }, function() end, { parse = "raw" })
cli.run = real_run
check("run() uses opts.cmd", seen and vim.deep_equal(seen.opts.cmd, { "docker-compose" }) and seen.opts.parse == "raw"
    and vim.deep_equal(seen.args, { "-f", "x.yml", "ps" }))

-- :DockerCompose with no compose CLI
compose_cmd.reset(); present = {}
local file = vim.fn.tempname() .. ".yml"
vim.fn.writefile({ "services:", "  web:", "    image: nginx" }, file)
vim.cmd("edit " .. file)
notes = {}
vim.cmd("DockerCompose"); settle()
local cpanel = require("docker.compose.panel")
check(":DockerCompose without compose opens no panel", not cpanel.is_open())
check(":DockerCompose says not found, not 'not a valid compose file'",
    last_note():find("not found", 1, true) ~= nil and last_note():find("not a valid", 1, true) == nil, last_note())

vim.fn.executable = real_executable
vim.notify = orig_notify
vim.fn.delete(file)
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
