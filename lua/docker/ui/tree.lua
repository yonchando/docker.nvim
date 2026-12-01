---Collapsible tree (nui.tree): section headers → items → container detail groups.
---
---The NuiTree lives only while the panel is open. Expand state and loaded data are
---kept in module-level `state`, so reopening the panel restores both instantly.

local M = {}

local ICON_COLLAPSED = "▸"
local ICON_EXPANDED = "▾"
local ICON_DOCKER = "󰡨" -- Nerd Font: nf-md-docker
local HELP_HINT = "󰘥 Help <?>" -- Nerd Font: nf-md-help

---@alias docker.NodeKind "title"|"section"|"item"|"empty"|"error"

---@class docker.TreeNode: NuiTree.Node
---@field id string Unique node id, e.g. "section:containers", "section:images:sha256:…"
---@field kind docker.NodeKind
---@field text? string Display text
---@field section? string Section id this node belongs to
---@field item? table Decoded docker JSON object (kind "item")
---@field icon? string Icon before the text (e.g. container state)
---@field icon_hl? string Highlight group for `icon`
---@field detail? string Grey text shown in brackets after the text
---@field expandable boolean Shows ▸/▾ and toggles, even with no children yet

---@class docker.SectionData
---@field items? table[] Loaded docker objects
---@field err? string Error from the last load

local state = {
    ---@type NuiTree|nil
    tree = nil,
    ---Expand state by node id; survives closing and reopening the panel.
    ---@type table<string, boolean>
    expanded = {},
    ---Loaded data by section id; survives closing and reopening the panel.
    ---@type table<string, docker.SectionData>
    data = {},
    ---Nodes that are loading, by node id: the running spinner and its current frame.
    ---@type table<string, { spinner: docker.Spinner, frame: string }>
    loading = {},
    ---Running docker jobs by section id; killed when the panel closes.
    ---@type table<string, vim.SystemObj>
    jobs = {},
}

---Default highlight links; users can override them (`default = true`).
local function set_highlights()
    vim.api.nvim_set_hl(0, "DockerSection", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "DockerIcon", { link = "Special", default = true })
    vim.api.nvim_set_hl(0, "DockerTitle", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "DockerTitleIcon", { link = "Special", default = true })
    vim.api.nvim_set_hl(0, "DockerHelpHint", { link = "Comment", default = true })
    vim.api.nvim_set_hl(0, "DockerSpinner", { link = "DiagnosticInfo", default = true })
    vim.api.nvim_set_hl(0, "DockerEmpty", { link = "Comment", default = true })
    vim.api.nvim_set_hl(0, "DockerError", { link = "DiagnosticError", default = true })
    vim.api.nvim_set_hl(0, "DockerRunning", { link = "DiagnosticOk", default = true })
    vim.api.nvim_set_hl(0, "DockerExited", { link = "DiagnosticError", default = true })
    vim.api.nvim_set_hl(0, "DockerPaused", { link = "DiagnosticWarn", default = true })
    vim.api.nvim_set_hl(0, "DockerCreated", { link = "Comment", default = true })
    vim.api.nvim_set_hl(0, "DockerDetail", { link = "Comment", default = true })
end

---Highlight group for a node's text.
local TEXT_HL = {
    section = "DockerSection",
    empty = "DockerEmpty",
    error = "DockerError",
}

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
    if node.icon then
        line:append(node.icon .. " ", node.icon_hl)
    end
    line:append(node.text, TEXT_HL[node.kind])
    if node.detail then
        line:append(" (" .. node.detail .. ")", "DockerDetail")
    end
    local loading = state.loading[node.id]
    if loading then
        line:append(" " .. loading.frame, "DockerSpinner")
    end
    return line
end

---Child nodes for a section from its cached data: items, "(none)", or the error.
---@param section_id string
---@return docker.TreeNode[]
local function child_nodes(section_id)
    local Tree = require("nui.tree")
    local data = state.data[section_id]
    if not data then
        return {}
    end
    local parent_id = "section:" .. section_id
    if data.err then
        return {
            Tree.Node({
                id = parent_id .. ":error",
                kind = "error",
                text = data.err,
                section = section_id,
                expandable = false,
            }),
        }
    end
    if #data.items == 0 then
        return {
            Tree.Node({
                id = parent_id .. ":empty",
                kind = "empty",
                text = "(none)",
                section = section_id,
                expandable = false,
            }),
        }
    end
    local spec = require("docker.sections").specs[section_id]
    local nodes, seen = {}, {}
    for i, item in ipairs(data.items) do
        -- Prefer docker's own id (stable across refreshes); images can share an ID
        -- (several tags), so de-duplicate with the position.
        local key = tostring(item.ID or item.Name or i)
        local id = parent_id .. ":" .. key
        if seen[id] then
            id = id .. "#" .. i
        end
        seen[id] = true
        local icon, icon_hl
        if spec.item_icon then
            icon, icon_hl = spec.item_icon(item)
        end
        table.insert(
            nodes,
            Tree.Node({
                id = id,
                kind = "item",
                text = spec.format_item(item),
                icon = icon,
                icon_hl = icon_hl,
                detail = spec.item_detail and spec.item_detail(item) or nil,
                section = section_id,
                item = item,
                expandable = false, -- TODO(step 8): containers expand into details
            })
        )
    end
    return nodes
end

---@return docker.TreeNode[]
local function root_nodes()
    local Tree = require("nui.tree")
    -- Title node: 2 lines (header + blank), not expandable, so <CR> on it is a no-op.
    local nodes = { Tree.Node({ id = "title", kind = "title", expandable = false }) }
    for _, spec in ipairs(require("docker.sections").ordered()) do
        -- Children come from the cache; an empty table (not nil) lets nui expand
        -- the node before data arrives.
        local node = Tree.Node({
            id = "section:" .. spec.id,
            kind = "section",
            text = spec.title,
            section = spec.id,
            expandable = true,
        }, child_nodes(spec.id))
        table.insert(nodes, node)
    end
    ---@cast nodes docker.TreeNode[]
    return nodes
end

---@param node_id string
---@return boolean
function M.is_loading(node_id)
    return state.loading[node_id] ~= nil
end

---Show (or hide) the animated spinner after a node's text. Idempotent.
---@param node_id string
---@param loading boolean
function M.set_loading(node_id, loading)
    local entry = state.loading[node_id]
    if loading then
        if entry or not state.tree then
            return
        end
        entry = { frame = "" }
        state.loading[node_id] = entry
        entry.spinner = require("docker.ui.spinner").start(function(frame)
            entry.frame = frame
            M.render()
        end)
    elseif entry then
        entry.spinner.stop()
        state.loading[node_id] = nil
        M.render()
    end
end

---Put a section's cached data into the live tree.
---@param section_id string
local function apply_children(section_id)
    if state.tree and state.tree:get_node("section:" .. section_id) then
        state.tree:set_nodes(child_nodes(section_id), "section:" .. section_id)
    end
end

---Run the section's docker command, with a spinner on its header, then cache and
---show the result. No-op if it is already loading.
---@param section_id string
function M.load_section(section_id)
    local node_id = "section:" .. section_id
    if state.jobs[section_id] or not state.tree then
        return
    end
    local spec = require("docker.sections").specs[section_id]
    local panel = require("docker.ui.panel")
    local gen = panel.generation()

    M.set_loading(node_id, true)
    local job
    job = require("docker.cli").run(spec.args, function(result)
        if state.jobs[section_id] == job then
            state.jobs[section_id] = nil
        end
        if panel.generation() ~= gen then
            return -- panel closed meanwhile; reset() already cleaned up
        end
        state.data[section_id] = result.ok and { items = result.items } or { err = result.err }
        apply_children(section_id)
        M.set_loading(node_id, false) -- re-renders
    end)
    state.jobs[section_id] = job
end

---Build the tree for a panel buffer, restore expand state and data, and render it.
---Expanded sections with no cached data (e.g. the panel closed mid-load) load now.
---@param bufnr integer
---@param buf_options table<string, any> The panel's buffer options; NuiTree would otherwise reset some (bufhidden=hide)
---@return NuiTree
function M.create(bufnr, buf_options)
    set_highlights()
    local Tree = require("nui.tree")
    local tree = Tree({
        bufnr = bufnr,
        buf_options = buf_options,
        nodes = root_nodes(),
        get_node_id = function(node)
            return node.id
        end,
        prepare_node = prepare_node,
    })
    state.tree = tree
    local to_load = {}
    for id, expanded in pairs(state.expanded) do
        local node = expanded and tree:get_node(id) --[[@as docker.TreeNode|nil]]
        if node then
            node:expand()
            if node.kind == "section" and not state.data[node.section] then
                table.insert(to_load, node.section)
            end
        end
    end
    tree:render()
    for _, section_id in ipairs(to_load) do
        M.load_section(section_id)
    end
    return tree
end

---Drop the tree (panel closed): stop spinners and kill running docker jobs.
---Expand state and cached data are kept.
function M.reset()
    for _, entry in pairs(state.loading) do
        entry.spinner.stop()
    end
    state.loading = {}
    for _, job in pairs(state.jobs) do
        pcall(job.kill, job, 15)
    end
    state.jobs = {}
    state.tree = nil
end

---Forget all cached data (next expand reloads).
function M.clear_cache()
    state.data = {}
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

---Expand/collapse the node under the cursor. A section loads on its first expand;
---later expands reuse the cache (refresh with `R`).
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
        if node.kind == "section" and not state.data[node.section] then
            M.load_section(node.section)
        end
    end
    M.render()
end

---Reload the section under the cursor (header or any of its items), expanding it
---if collapsed. The old items stay visible until the new ones arrive.
function M.refresh_node()
    local node = node_under_cursor()
    local section_id = node and node.section
    if not section_id or not state.tree then
        return
    end
    local header = state.tree:get_node("section:" .. section_id)
    if header and not header:is_expanded() then
        header:expand()
        state.expanded[header.id] = true
        M.render()
    end
    M.load_section(section_id)
end

---Redraw the tree into its buffer.
function M.render()
    if state.tree and vim.api.nvim_buf_is_valid(state.tree.bufnr) then
        state.tree:render()
    end
end

return M
