---Section specs: which docker command fills each header, and how items render.

local M = {}

---@class docker.Section
---@field id string
---@field title string Header text
---@field args string[] Arguments passed to `docker`
---@field format_item fun(item: table): string One display line per item
---@field expandable? boolean Items have children (containers → inspect)

local FORMAT = { "--format", "{{json .}}" }

---@param ... string[]
---@return string[]
local function args(...)
    return vim.list_extend(vim.list_extend({}, ...), FORMAT)
end

---TODO(step 7/9): richer formatting, status icons, highlights.
---@type table<string, docker.Section>
M.specs = {
    containers = {
        id = "containers",
        title = "Containers",
        args = args({ "ps", "-a" }),
        expandable = true,
        format_item = function(item)
            return string.format("%s  %s  %s", item.Names or "?", item.Image or "", item.Status or "")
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
