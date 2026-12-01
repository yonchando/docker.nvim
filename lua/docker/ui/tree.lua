---Collapsible tree (nui.tree): section headers → items → container detail groups.
---
---The NuiTree lives only while the panel is open, but expand state is kept in
---module-level `state`, so reopening the panel restores what was expanded.

local M = {}

local ICON_COLLAPSED = "▸"
local ICON_EXPANDED = "▾"
local ICON_DOCKER = "" -- Nerd Font: nf-linux-docker
local HELP_HINT = "󰘥 Help <?>" -- Nerd Font: nf-md-help

---@class docker.TreeNode: NuiTree.Node
---@field id string Unique node id, e.g. "section:containers"
---@field kind "title"|"section" Node type (items and detail groups come in later steps)
---@field text? string Display text
---@field section? string Section id this node belongs to
---@field expandable boolean Shows ▸/▾ and toggles, even with no children yet

local state = {
    ---@type NuiTree|nil
    tree = nil,
    ---Expand state by node id; survives closing and reopening the panel.
    ---@type table<string, boolean>
    expanded = {},
}

---Default highlight links; users can override them (`default = true`).
local function set_highlights()
    vim.api.nvim_set_hl(0, "DockerSection", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "DockerIcon", { link = "Special", default = true })
    vim.api.nvim_set_hl(0, "DockerTitle", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "DockerTitleIcon", { link = "Special", default = true })
    vim.api.nvim_set_hl(0, "DockerHelpHint", { link = "Comment", default = true })
end

---Width of the panel window, or the configured width before it exists.
---@return integer
local function panel_width()
    local _, winid = require("docker.ui.panel").handles()
    if winid then
        return vim.api.nvim_win_get_width(winid)
    end
    local width = require("docker.config").options.width
    return type(width) == "number" and width or 40
end

---Title line ("  Docker ... 󰘥 Help <?>", right part right-aligned) plus a blank line.
---@return NuiLine[]
local function prepare_title()
    local Line = require("nui.line")
    local left_icon, left_text = ICON_DOCKER .. " ", "Docker"
    local used = vim.fn.strdisplaywidth(left_icon .. left_text) + vim.fn.strdisplaywidth(HELP_HINT)
    local line = Line()
    line:append(left_icon, "DockerTitleIcon")
    line:append(left_text, "DockerTitle")
    line:append(string.rep(" ", math.max(1, panel_width() - used)))
    line:append(HELP_HINT, "DockerHelpHint")
    return { line, Line() }
end

---@param node docker.TreeNode
---@return NuiLine|NuiLine[]
local function prepare_node(node)
    if node.kind == "title" then
        return prepare_title()
    end
    local Line = require("nui.line")
    local line = Line()
    line:append(string.rep("  ", node:get_depth() - 1))
    if node.expandable then
        line:append((node:is_expanded() and ICON_EXPANDED or ICON_COLLAPSED) .. " ", "DockerIcon")
    else
        line:append("  ")
    end
    line:append(node.text, node.kind == "section" and "DockerSection" or nil)
    return line
end

---@return docker.TreeNode[]
local function section_nodes()
    local Tree = require("nui.tree")
    -- Title node: 2 lines (header + blank), not expandable, so <CR> on it is a no-op.
    local nodes = { Tree.Node({ id = "title", kind = "title", expandable = false }) }
    for _, spec in ipairs(require("docker.sections").ordered()) do
        -- An empty children table (not nil) lets nui expand the node before data arrives.
        local node = Tree.Node({
            id = "section:" .. spec.id,
            kind = "section",
            text = spec.title,
            section = spec.id,
            expandable = true,
        }, {})
        table.insert(nodes, node)
    end
    ---@cast nodes docker.TreeNode[]
    return nodes
end

---Build the tree for a panel buffer, restore expand state and render it.
---@param bufnr integer
---@param buf_options table<string, any> The panel's buffer options; NuiTree would otherwise reset some (bufhidden=hide)
---@return NuiTree
function M.create(bufnr, buf_options)
    set_highlights()
    local Tree = require("nui.tree")
    local tree = Tree({
        bufnr = bufnr,
        buf_options = buf_options,
        nodes = section_nodes(),
        get_node_id = function(node)
            return node.id
        end,
        prepare_node = prepare_node,
    })
    for id, expanded in pairs(state.expanded) do
        local node = expanded and tree:get_node(id)
        if node then
            node:expand()
        end
    end
    state.tree = tree
    tree:render()
    return tree
end

---Drop the tree (panel closed). Expand state is kept.
function M.reset()
    state.tree = nil
end

---@return docker.TreeNode|nil
local function node_under_cursor()
    if not state.tree then
        return nil
    end
    ---@type docker.TreeNode|nil
    local node = state.tree:get_node()
    return node
end

---Called when a node is expanded.
---TODO(step 7): start loading the section's items (spinner + docker cli).
---@param node docker.TreeNode
local function on_expand(node)
    local _ = node
end

---Expand/collapse the node under the cursor.
function M.toggle_node()
    local node = node_under_cursor()
    if not node or not node.expandable then
        return
    end
    if node:is_expanded() then
        node:collapse()
        state.expanded[node.id] = nil
    else
        node:expand()
        state.expanded[node.id] = true
        on_expand(node)
    end
    M.render()
end

---Re-fetch the section (or container) under the cursor.
---TODO(step 7)
function M.refresh_node()
end

---Redraw the tree into its buffer.
function M.render()
    if state.tree and vim.api.nvim_buf_is_valid(state.tree.bufnr) then
        state.tree:render()
    end
end

return M
