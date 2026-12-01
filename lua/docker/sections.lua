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

---Container state → Nerd Font icon (Material Design circles) and highlight group.
local STATE_ICONS = {
    running = { "󰗠", "DockerRunning" }, -- nf-md-check_circle
    exited = { "󰅙", "DockerExited" }, -- nf-md-close_circle
    dead = { "󰅙", "DockerExited" },
    paused = { "󰏦", "DockerPaused" }, -- nf-md-pause_circle
    restarting = { "󰏦", "DockerPaused" },
}
local OTHER_STATE_ICON = { "󰝦", "DockerCreated" } -- nf-md-circle_outline: created, removing, unknown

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
            local icon = STATE_ICONS[item.State] or OTHER_STATE_ICON
            return icon[1], icon[2]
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
            return string.format("%s:%s  %s", item.Repository or "?", item.Tag or "", item.Size or "")
        end,
    },
    volumes = {
        id = "volumes",
        title = "Volumes",
        args = args({ "volume", "ls" }),
        format_item = function(item)
            return string.format("%s  %s", item.Name or "?", item.Driver or "")
        end,
    },
    networks = {
        id = "networks",
        title = "Networks",
        args = args({ "network", "ls" }),
        format_item = function(item)
            return string.format("%s  %s", item.Name or "?", item.Driver or "")
        end,
    },
}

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
