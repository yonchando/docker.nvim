---Async wrapper around the docker CLI.
---
---Runs `docker <args>` with vim.system and calls back on the main loop with a
---parsed result. It never throws: a missing executable, a non-zero exit, a timeout
---and unparsable output all come back as `{ ok = false, err = "..." }`.

local M = {}

---Kill docker after this many milliseconds.
M.timeout = 30000

---@alias docker.CliParse
---| "lines" # one JSON object per line (`--format '{{json .}}'`) → items[]
---| "json"  # the whole stdout is one JSON value (e.g. `docker inspect`) → items = value (array)
---| "raw"   # no parsing → items = {}, use result.stdout

---@class docker.CliOpts
---@field parse? docker.CliParse Default "lines"
---@field timeout? integer Milliseconds; default M.timeout
---@field cmd? string[] Executable + leading args; default { "docker" } (e.g. { "docker-compose" })

---@class docker.CliResult
---@field ok boolean
---@field items table[] Decoded JSON objects (empty on error)
---@field err? string One-line, human-readable error when `ok` is false
---@field code? integer Exit code (nil when docker could not be started)
---@field missing? boolean The executable is not on PATH
---@field stdout? string
---@field stderr? string

---Exit codes of a docker client that was terminated: it traps SIGTERM/SIGINT and
---exits 128+signal instead of dying from the signal.
local STOPPED_CODES = { [130] = true, [143] = true }

---@param stderr string|nil
---@param code integer
---@return string
local function describe_failure(stderr, code)
    local text = vim.trim(stderr or "")
    local lower = text:lower()
    if
        lower:find("cannot connect to the docker daemon", 1, true)
        or lower:find("is the docker daemon running", 1, true)
        or (lower:find("failed to connect to the docker api", 1, true) and lower:find("daemon is running", 1, true))
    then
        return "Docker daemon is not running"
    end
    if text:find("permission denied", 1, true) and text:find("docker.sock", 1, true) then
        return "Permission denied on the Docker socket (add your user to the docker group)"
    end
    local first = vim.split(text, "\n", { plain = true })[1] or ""
    first = first:gsub("^[Ee]rror[^:]*:%s*", "")
    if first == "" then
        return string.format("docker exited with code %d", code)
    end
    return first
end

---Friendly message for a missing executable, with a hint for WSL (where docker
---comes from Docker Desktop's WSL integration).
---@param exe string
---@return string
function M.missing_message(exe)
    local msg = exe .. " executable not found on PATH"
    if vim.fn.has("wsl") == 1 then
        msg = msg .. " (on WSL, enable WSL integration in Docker Desktop)"
    end
    return msg
end

---@param stdout string
---@return table[]|nil items, string|nil err
local function parse_lines(stdout)
    local items = {}
    local n = 0
    for line in vim.gsplit(stdout, "\n", { plain = true }) do
        n = n + 1
        if vim.trim(line) ~= "" then
            local ok, value = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
            if not ok or type(value) ~= "table" then
                return nil, string.format("could not parse docker output (line %d)", n)
            end
            table.insert(items, value)
        end
    end
    return items
end

---@param stdout string
---@return table[]|nil items, string|nil err
local function parse_json(stdout)
    if vim.trim(stdout) == "" then
        return {}
    end
    local ok, value = pcall(vim.json.decode, stdout, { luanil = { object = true, array = true } })
    if not ok or type(value) ~= "table" then
        return nil, "could not parse docker output"
    end
    return value
end

---@param res vim.SystemCompleted
---@param parse docker.CliParse
---@param timeout_ms? integer Set when our timeout timer killed the job
---@return docker.CliResult
function M._to_result(res, parse, timeout_ms)
    local result = { ok = false, items = {}, code = res.code, stdout = res.stdout, stderr = res.stderr }
    if timeout_ms then
        result.err = string.format("docker timed out after %gs", timeout_ms / 1000)
        return result
    end
    if (res.signal or 0) ~= 0 or STOPPED_CODES[res.code] then
        result.err = "docker was stopped"
        return result
    end
    if res.code ~= 0 then
        result.err = describe_failure(res.stderr, res.code)
        return result
    end
    if parse == "raw" then
        result.ok = true
        return result
    end
    local items, err = (parse == "json" and parse_json or parse_lines)(res.stdout or "")
    if not items then
        result.err = err
        return result
    end
    result.ok = true
    result.items = items
    return result
end

---Run `docker <args>` (or `opts.cmd <args>`) without blocking. `cb` runs on the main loop (vim.schedule),
---so it may touch buffers and windows. It is called exactly once, unless the job
---is killed through the returned handle, in which case it is still called with
---an error result.
---@param args string[] e.g. { "ps", "-a", "--format", "{{json .}}" }
---@param cb fun(result: docker.CliResult)
---@param opts? docker.CliOpts
---@return vim.SystemObj|nil job Handle (`job:kill(15)` to cancel); nil if docker could not start
function M.run(args, cb, opts)
    opts = opts or {}
    local parse = opts.parse or "lines"

    local function finish(result)
        vim.schedule(function()
            cb(result)
        end)
    end

    local cmd = vim.list_extend({}, opts.cmd or { "docker" })
    if vim.fn.executable(cmd[1]) ~= 1 then
        finish({ ok = false, items = {}, err = M.missing_message(cmd[1]), missing = true })
        return nil
    end
    vim.list_extend(cmd, args)
    local timeout = opts.timeout or M.timeout
    -- Own timeout timer: vim.system's `timeout` reports exit code 124 only when the
    -- process dies from the signal, but the docker client traps SIGTERM (exit 143).
    local timer = assert(vim.uv.new_timer())
    local timed_out = false
    local function stop_timer()
        timer:stop()
        if not timer:is_closing() then
            timer:close()
        end
    end

    local ok, job = pcall(vim.system, cmd, { text = true }, function(res)
        stop_timer()
        finish(M._to_result(res, parse, timed_out and timeout or nil))
    end)
    if not ok then
        stop_timer()
        finish({ ok = false, items = {}, err = "could not start docker: " .. tostring(job) })
        return nil
    end
    timer:start(timeout, 0, function()
        timed_out = true
        pcall(job.kill, job, 15)
    end)
    return job
end

return M
