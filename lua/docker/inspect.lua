---Container details: `docker inspect <id>` → Ports / Networks / Volumes / Env groups.

local M = {}

---@class docker.ContainerDetails
---@field image? string   Config.Image, e.g. "postgres", "otel/opentelemetry-collector-contrib"
---@field ports string[]    e.g. "8080 → 80/tcp", "127.0.0.1:5432 → 5432/tcp", "9000/tcp (not published)"
---@field networks string[] e.g. "bridge  172.17.0.2" (name only when stopped)
---@field volumes string[]  e.g. "pgdata → /var/lib/postgresql (volume, rw)"
---@field env string[]      e.g. "PATH=/usr/bin"

---Detail groups in display order: key in docker.ContainerDetails and its title.
M.groups = {
    { key = "ports", title = "Ports" },
    { key = "networks", title = "Networks" },
    { key = "volumes", title = "Volumes" },
    { key = "env", title = "Env" },
}

local ANY_HOST = { [""] = true, ["0.0.0.0"] = true, ["::"] = true }

---@param port string e.g. "80/tcp"
---@return integer, string
local function port_sort_key(port)
    local num, proto = port:match("^(%d+)/?(%a*)$")
    return tonumber(num) or 0, proto or ""
end

---Published bindings (running: NetworkSettings.Ports, stopped: HostConfig.PortBindings)
---plus exposed-but-unpublished ports. Duplicate 0.0.0.0/:: bindings collapse into one.
---@param data table
---@return string[]
local function parse_ports(data)
    local ns_ports = vim.tbl_get(data, "NetworkSettings", "Ports") or {}
    local bindings = next(ns_ports) and ns_ports or (vim.tbl_get(data, "HostConfig", "PortBindings") or {})

    local ports = {} ---@type table<string, true>
    for port in pairs(bindings) do
        ports[port] = true
    end
    for port in pairs(vim.tbl_get(data, "Config", "ExposedPorts") or {}) do
        ports[port] = true
    end
    local sorted = vim.tbl_keys(ports)
    table.sort(sorted, function(a, b)
        local na, pa = port_sort_key(a)
        local nb, pb = port_sort_key(b)
        return na == nb and pa < pb or na < nb
    end)

    local lines = {}
    for _, port in ipairs(sorted) do
        local seen = {}
        local published = false
        for _, binding in ipairs(bindings[port] or {}) do
            local host_ip, host_port = binding.HostIp or "", binding.HostPort or ""
            local host = ANY_HOST[host_ip] and host_port or (host_ip .. ":" .. host_port)
            if host ~= "" and not seen[host] then
                seen[host] = true
                published = true
                table.insert(lines, host .. " → " .. port)
            end
        end
        if not published then
            table.insert(lines, port .. " (not published)")
        end
    end
    return lines
end

---@param data table
---@return string[]
local function parse_networks(data)
    local networks = vim.tbl_get(data, "NetworkSettings", "Networks") or {}
    local names = vim.tbl_keys(networks)
    table.sort(names)
    local lines = {}
    for _, name in ipairs(names) do
        local ip = networks[name].IPAddress or ""
        table.insert(lines, ip ~= "" and (name .. "  " .. ip) or name)
    end
    return lines
end

---@param data table
---@return string[]
local function parse_volumes(data)
    local lines = {}
    for _, mount in ipairs(data.Mounts or {}) do
        -- Named volumes read better by name than by /var/lib/docker/volumes/<name>/_data.
        local source = (mount.Type == "volume" and mount.Name and mount.Name ~= "") and mount.Name or mount.Source or "?"
        local mode = mount.RW == false and "ro" or "rw"
        table.insert(
            lines,
            string.format("%s → %s (%s, %s)", source, mount.Destination or "?", mount.Type or "?", mode)
        )
    end
    return lines
end

---@param data table
---@return string[]
local function parse_env(data)
    local lines = {}
    for _, var in ipairs(vim.tbl_get(data, "Config", "Env") or {}) do
        table.insert(lines, var)
    end
    return lines
end

---Parse one decoded `docker inspect` object.
---@param data table
---@return docker.ContainerDetails
function M.parse(data)
    local image = vim.tbl_get(data, "Config", "Image")
    return {
        image = (type(image) == "string" and image ~= "") and image or nil,
        ports = parse_ports(data),
        networks = parse_networks(data),
        volumes = parse_volumes(data),
        env = parse_env(data),
    }
end

---Fetch and parse details for one container. `cb` runs on the main loop.
---@param id string Container id or name
---@param cb fun(ok: boolean, details: docker.ContainerDetails|nil, err: string|nil)
---@return vim.SystemObj|nil job
function M.fetch(id, cb)
    return require("docker.cli").run({ "inspect", "--type", "container", id }, function(result)
        if not result.ok then
            cb(false, nil, result.err)
            return
        end
        local data = result.items[1]
        if type(data) ~= "table" then
            cb(false, nil, "no such container: " .. id)
            return
        end
        local ok, details = pcall(M.parse, data)
        if not ok then
            cb(false, nil, "could not read container details")
            return
        end
        cb(true, details)
    end, { parse = "json" })
end

return M
