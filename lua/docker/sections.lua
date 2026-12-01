---Section specs: which docker command fills each header, and how items render.

local M = {}

---@class docker.Section
---@field id string
---@field title string Header text
---@field args string[] Arguments passed to `docker`
---@field format_item fun(item: table): string One display line per item
---@field item_icon? fun(item: table): string, string Icon shown before the text, and its highlight group
---@field item_detail? fun(item: table): string|nil Grey text shown in brackets after the text
---@field expandable? boolean Items have children (containers → inspect)

local FORMAT = { "--format", "{{json .}}" }

---Container state → key in config `icons.state`, and highlight group.
---The glyphs themselves live in config (docker.IconsConfig).
local STATE_KEYS = {
    running = { "running", "DockerRunning" },
    exited = { "exited", "DockerExited" },
    dead = { "exited", "DockerExited" },
    paused = { "paused", "DockerPaused" },
    restarting = { "paused", "DockerPaused" },
}
local OTHER_STATE = { "other", "DockerCreated" } -- created, removing, unknown

---@param key "running"|"exited"|"paused"|"other"
---@return string
local function state_icon(key)
    return require("docker.config").options.icons.state[key]
end

---@param ... string[]
---@return string[]
local function args(...)
    return vim.list_extend(vim.list_extend({}, ...), FORMAT)
end

---Section specs, in no particular order (display order comes from config.sections).
---@type table<string, docker.Section>
M.specs = {
    containers = {
        id = "containers",
        title = "Containers",
        args = args({ "ps", "-a" }),
        expandable = true,
        format_item = function(item)
            return item.Names or "?"
        end,
        item_icon = function(item)
            local state = STATE_KEYS[item.State] or OTHER_STATE
            return state_icon(state[1]), state[2]
        end,
        item_detail = function(item)
            local status = item.Status
            return (status and status ~= "") and status or nil
        end,
    },
    images = {
        id = "images",
        title = "Images",
        args = args({ "images" }),
        format_item = function(item)
            return string.format("%s:%s", item.Repository or "?", item.Tag or "")
        end,
        -- In use = at least one container (running or stopped) was created from it.
        -- Older Docker versions report "N/A", which counts as unused.
        item_icon = function(item)
            if (tonumber(item.Containers) or 0) > 0 then
                return state_icon("running"), "DockerRunning"
            end
            return state_icon("other"), "DockerCreated"
        end,
        item_detail = function(item)
            local size = item.Size
            return (size and size ~= "") and size or nil
        end,
    },
    volumes = {
        id = "volumes",
        title = "Volumes",
        args = args({ "volume", "ls" }),
        format_item = function(item)
            return item.Name or "?"
        end,
        item_detail = function(item)
            local driver = item.Driver
            return (driver and driver ~= "") and driver or nil
        end,
    },
    networks = {
        id = "networks",
        title = "Networks",
        args = args({ "network", "ls" }),
        format_item = function(item)
            return item.Name or "?"
        end,
        item_detail = function(item)
            local driver = item.Driver
            return (driver and driver ~= "") and driver or nil
        end,
    },
}

---Icon and highlight for a container state ("running", "exited", ...), as used by
---the containers section; also used by the compose panel's services.
---@param state string|nil
---@return string icon, string hl
function M.state_icon(state)
    local key = STATE_KEYS[state] or OTHER_STATE
    return state_icon(key[1]), key[2]
end

---Sections in the order set by config.
---@return docker.Section[]
function M.ordered()
    local list = {}
    for _, id in ipairs(require("docker.config").options.sections) do
        if M.specs[id] then
            table.insert(list, M.specs[id])
        end
    end
    return list
end

return M
