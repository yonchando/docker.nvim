---Collapsible tree (nui.tree): section headers → items → container detail groups.
---
---The NuiTree lives only while the panel is open. Expand state and loaded data are
---kept in module-level `state`, so reopening the panel restores both instantly.

local M = {}

---Icons from config (read at render time so setup() changes apply).
---@return docker.IconsConfig
local function icons()
    return require("docker.config").options.icons
end

---`icon .. " "`, or "" when the icon is empty (hidden).
---@param icon string|nil
---@return string
local function with_space(icon)
    return (icon and icon ~= "") and (icon .. " ") or ""
end

---@alias docker.NodeKind "title"|"section"|"item"|"group"|"detail"|"empty"|"error"

---@class docker.TreeNode: NuiTree.Node
---@field id string Unique node id, e.g. "section:containers", "section:images:sha256:…"
---@field kind docker.NodeKind
---@field text? string Display text
---@field section? string Section id this node belongs to
---@field item? table Decoded docker JSON object (kind "item")
---@field icon? string Icon before the text (e.g. container state)
---@field icon_hl? string Highlight group for `icon`
---@field label? string Label before the text, e.g. "Image:" (hl DockerGroup)
---@field detail? string Grey text shown in brackets after the text (also counts: "Containers (5)")
---@field container? string Container ID (container items and everything under them)
---@field owner? string Node id of the container item a group/detail line belongs to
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
    ---Container details by container ID (`docker inspect`); survives close/reopen.
    ---@type table<string, { details?: docker.ContainerDetails, err?: string }>
    details = {},
    ---Running `docker inspect` jobs by container ID.
    ---@type table<string, vim.SystemObj>
    detail_jobs = {},
}

---Colour-only copy of `source` (follows links): fg/ctermfg, no italic/bold/underline,
---so glyphs never pick up a colourscheme's font style (e.g. an italic Comment).
---Falls back to a plain link if the source has no foreground colour.
---@param source string
---@return vim.api.keyset.highlight
local function color_of(source)
    local hl = vim.api.nvim_get_hl(0, { name = source, link = false })
    if not hl.fg and not hl.ctermfg then
        return { link = source, default = true }
    end
    return { fg = hl.fg, ctermfg = hl.ctermfg, default = true }
end

---Default highlights; users can override them (`default = true`). Text groups link
---to standard groups; icon groups copy only the colour (see color_of).
function M.set_highlights()
    local set = vim.api.nvim_set_hl
    -- text
    set(0, "DockerSection", { link = "Title", default = true })
    set(0, "DockerTitle", { link = "Title", default = true })
    set(0, "DockerHelpHint", { link = "Comment", default = true })
    set(0, "DockerSpinner", { link = "DiagnosticInfo", default = true })
    set(0, "DockerEmpty", { link = "Comment", default = true })
    set(0, "DockerError", { link = "DiagnosticError", default = true })
    set(0, "DockerDetail", { link = "Comment", default = true })
    set(0, "DockerGroup", { link = "Label", default = true })
    set(0, "DockerConsoleHeader", { link = "Title", default = true })
    set(0, "DockerConsoleOk", { link = "DiagnosticOk", default = true })
    set(0, "DockerConsoleWarn", { link = "DiagnosticWarn", default = true })
    -- icons: colour only
    set(0, "DockerIcon", color_of("Special"))
    set(0, "DockerTitleIcon", color_of("Special"))
    set(0, "DockerRunning", color_of("DiagnosticOk"))
    set(0, "DockerExited", color_of("DiagnosticError"))
    set(0, "DockerPaused", color_of("DiagnosticWarn"))
    set(0, "DockerCreated", color_of("Comment"))
end

local highlight_autocmd = false

---Re-apply highlights after `:colorscheme` (it clears every group, and the copied
---icon colours must follow the new scheme).
local function watch_colorscheme()
    if highlight_autocmd then
        return
    end
    highlight_autocmd = true
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("DockerHighlights", { clear = true }),
        callback = function()
            M.set_highlights()
            M.render()
        end,
    })
end

---Highlight group for a node's text.
local TEXT_HL = {
    section = "DockerSection",
    empty = "DockerEmpty",
    error = "DockerError",
    group = "DockerGroup",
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
    local left_icon, left_text = with_space(icons().docker), "Docker"
    local hint = with_space(icons().help) .. "Help <?>"
    local used = vim.fn.strdisplaywidth(left_icon .. left_text) + vim.fn.strdisplaywidth(hint)
    local line = Line()
    line:append(left_icon, "DockerTitleIcon")
    line:append(left_text, "DockerTitle")
    line:append(string.rep(" ", math.max(1, panel_width() - used)))
    line:append(hint, "DockerHelpHint")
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
    local ic = icons()
    -- Non-expandable nodes get blank space as wide as the arrow, so text lines up.
    local slot = math.max(vim.fn.strdisplaywidth(with_space(ic.collapsed)), vim.fn.strdisplaywidth(with_space(ic.expanded)))
    local arrow = node.expandable and with_space(node:is_expanded() and ic.expanded or ic.collapsed) or ""
    line:append(arrow, "DockerIcon")
    line:append(string.rep(" ", slot - vim.fn.strdisplaywidth(arrow)))
    if node.label then
        line:append(node.label .. " ", "DockerGroup")
    end
    if node.icon and node.icon ~= "" then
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

---Child nodes of a container item from the inspect cache: Ports / Networks /
---Volumes / Env groups (each with its lines or "(none)"), or the error.
---@param cid string Container ID
---@param item_id string The container item's node id
---@return docker.TreeNode[]
local function container_children(cid, item_id)
    local Tree = require("nui.tree")
    local cached = state.details[cid]
    if not cached then
        return {}
    end
    local base = { section = "containers", container = cid, owner = item_id, expandable = false }
    if cached.err then
        return { Tree.Node(vim.tbl_extend("force", base, { id = item_id .. ":error", kind = "error", text = cached.err })) }
    end
    local groups = {}
    if cached.details.image then
        table.insert(
            groups,
            Tree.Node(vim.tbl_extend("force", base, {
                id = item_id .. ":image",
                kind = "detail",
                label = "Image:",
                text = cached.details.image,
            }))
        )
    end
    for _, group in ipairs(require("docker.inspect").groups) do
        local group_id = item_id .. ":" .. group.key
        local lines = cached.details[group.key] or {}
        local children = {}
        for i, text in ipairs(lines) do
            table.insert(
                children,
                Tree.Node(vim.tbl_extend("force", base, { id = group_id .. ":" .. i, kind = "detail", text = text }))
            )
        end
        if #children == 0 then
            children = {
                Tree.Node(vim.tbl_extend("force", base, { id = group_id .. ":empty", kind = "empty", text = "(none)" })),
            }
        end
        table.insert(
            groups,
            Tree.Node(
                vim.tbl_extend("force", base, {
                    id = group_id,
                    kind = "group",
                    text = group.title,
                    detail = tostring(#lines),
                    expandable = true,
                }),
                children
            )
        )
    end
    return groups
end

---Grey count shown after a section title once its items are loaded.
---@param section_id string
---@return string|nil
local function section_count(section_id)
    local data = state.data[section_id]
    if not data then
        return nil
    end
    -- "error" keeps a failure visible on a collapsed header (e.g. docker missing).
    return data.items and tostring(#data.items) or "error"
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
        -- Expandable items (containers) get their details from the inspect cache;
        -- an empty children table lets nui expand them before the details arrive.
        local cid = spec.expandable and item.ID or nil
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
                container = cid,
                item = item,
                expandable = cid ~= nil,
            }, cid and container_children(cid, id) or nil)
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
            detail = section_count(spec.id),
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
            M.request_render() -- all spinners share one tick: one render, not one each
        end)
        M.render() -- show the first frame now
    elseif entry then
        entry.spinner.stop()
        state.loading[node_id] = nil
        M.render()
    end
end

---Re-expand nodes under `parent_id` (all roots when nil) that the user had expanded,
---and return expanded containers whose details are not cached yet.
---@param parent_id string|nil
---@param to_load? docker.TreeNode[]
---@return docker.TreeNode[] to_load
local function restore_expanded(parent_id, to_load)
    to_load = to_load or {}
    for _, node in ipairs(state.tree:get_nodes(parent_id)) do
        ---@cast node docker.TreeNode
        if state.expanded[node.id] then
            node:expand()
            if node.kind == "item" and node.container and not state.details[node.container] then
                table.insert(to_load, node)
            end
        end
        if node:has_children() then
            restore_expanded(node.id, to_load)
        end
    end
    return to_load
end

local load_container -- forward declaration

---Put a section's cached data into the live tree, keep expand state, and load
---details of expanded containers that are missing them.
---@param section_id string
---Put the spinner back on containers whose action (start/stop/...) is still running,
---e.g. after the panel was closed and reopened.
local function restore_busy()
    if not state.tree or not package.loaded["docker.actions"] then
        return
    end
    for _, node_id in ipairs(require("docker.actions").busy_nodes()) do
        if state.tree:get_node(node_id) then
            M.set_loading(node_id, true)
        end
    end
end

local function apply_children(section_id)
    local header = state.tree and state.tree:get_node("section:" .. section_id)
    if not header then
        return
    end
    header.detail = section_count(section_id)
    state.tree:set_nodes(child_nodes(section_id), header.id)
    if section_id == "containers" then
        restore_busy()
    end
    for _, node in ipairs(restore_expanded(header.id)) do
        load_container(node.container, node.id)
    end
end

---Run `docker inspect` for a container, with a spinner on its line, then cache and
---show the detail groups. No-op if it is already loading.
---@param cid string Container ID
---@param node_id string The container item's node id
load_container = function(cid, node_id)
    if state.detail_jobs[cid] or not state.tree then
        return
    end
    local panel = require("docker.ui.panel")
    local gen = panel.generation()
    M.set_loading(node_id, true)
    local job
    job = require("docker.inspect").fetch(cid, function(ok, details, err)
        if state.detail_jobs[cid] == job then
            state.detail_jobs[cid] = nil
        end
        if panel.generation() ~= gen then
            return -- panel closed meanwhile
        end
        state.details[cid] = ok and { details = details } or { err = err }
        if state.tree:get_node(node_id) then
            state.tree:set_nodes(container_children(cid, node_id), node_id)
            restore_expanded(node_id)
        end
        M.set_loading(node_id, false) -- re-renders
    end)
    state.detail_jobs[cid] = job
end
M.load_container = function(cid, node_id)
    load_container(cid, node_id)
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
        state.data[section_id].loaded_at = vim.uv.now()
        if section_id == "containers" then
            state.details = {} -- a refreshed list means fresh details too
        end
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
    M.set_highlights()
    watch_colorscheme()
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
    local containers = restore_expanded(nil)
    tree:render()
    restore_busy()
    local opts = require("docker.config").options
    for _, node in ipairs(tree:get_nodes()) do
        ---@cast node docker.TreeNode
        if node.kind == "section" then
            local data = state.data[node.section]
            local stale = not data or vim.uv.now() - (data.loaded_at or 0) >= opts.reuse_seconds * 1000
            -- load_on_open: every section (cached lists stay visible until fresh ones
            -- arrive); otherwise only expanded sections that were never loaded.
            if (opts.load_on_open and stale) or (node:is_expanded() and not data) then
                M.load_section(node.section)
            end
        end
    end
    for _, node in ipairs(containers) do
        load_container(node.container, node.id)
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
    for _, jobs in ipairs({ state.jobs, state.detail_jobs }) do
        for _, job in pairs(jobs) do
            pcall(job.kill, job, 15)
        end
    end
    state.jobs = {}
    state.detail_jobs = {}
    state.tree = nil
end

---Forget all cached data (next expand reloads).
function M.clear_cache()
    state.data = {}
    state.details = {}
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

---@class docker.ContainerTarget
---@field id string Container ID
---@field name string Container name
---@field state? string Docker state ("running", "exited", ...)
---@field node_id string The container item's node id (for its spinner)

---The container under the cursor: its own line or any line under it (Image,
---groups, detail lines, error). Nil elsewhere.
---@param node docker.TreeNode|nil
---@return docker.ContainerTarget|nil
local function target_of(node)
    if not node or not node.container or not state.tree then
        return nil
    end
    local item = state.tree:get_node(node.owner or node.id) --[[@as docker.TreeNode|nil]]
    local data = item and item.item or {}
    return {
        id = node.container,
        name = data.Names or node.container,
        state = data.State,
        node_id = item and item.id or node.id,
    }
end

---@return docker.ContainerTarget|nil
function M.container_under_cursor()
    return target_of(node_under_cursor())
end

---Every container with a line in [first, last] (its own line or any line under
---it), once each, in panel order.
---@param first integer
---@param last integer
---@return docker.ContainerTarget[]
function M.containers_in_range(first, last)
    local targets, seen = {}, {}
    if not state.tree then
        return targets
    end
    for lnum = first, last do
        local t = target_of(state.tree:get_node(lnum) --[[@as docker.TreeNode|nil]])
        if t and not seen[t.id] then
            seen[t.id] = true
            table.insert(targets, t)
        end
    end
    return targets
end

---@class docker.ImageTarget
---@field id string What to pass to `docker rmi`: "repo:tag", or the image ID when untagged
---@field name string Same, for messages
---@field node_id string The image item's node id (for its spinner)

---The tag identifies the line: several tags can share one image ID, and
---`docker rmi <ID>` refuses those.
---@param node docker.TreeNode|nil
---@return docker.ImageTarget|nil
local function image_of(node)
    if not node or node.kind ~= "item" or node.section ~= "images" then
        return nil
    end
    local item = node.item or {}
    local repo, tag = item.Repository, item.Tag
    local tagged = repo and tag and repo ~= "" and tag ~= "" and repo ~= "<none>" and tag ~= "<none>"
    local ref = tagged and (repo .. ":" .. tag) or item.ID
    return ref and { id = ref, name = ref, node_id = node.id } or nil
end

---@return docker.ImageTarget|nil
function M.image_under_cursor()
    return image_of(node_under_cursor())
end

---Every image with a line in [first, last], once each, in panel order.
---@param first integer
---@param last integer
---@return docker.ImageTarget[]
function M.images_in_range(first, last)
    local targets, seen = {}, {}
    if not state.tree then
        return targets
    end
    for lnum = first, last do
        local t = image_of(state.tree:get_node(lnum) --[[@as docker.TreeNode|nil]])
        if t and not seen[t.id] then
            seen[t.id] = true
            table.insert(targets, t)
        end
    end
    return targets
end

---Section id of the line under the cursor (header or any line in it); nil on the title.
---@return string|nil
function M.section_under_cursor()
    local node = node_under_cursor()
    return node and node.section or nil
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
        elseif node.kind == "item" and node.container and not state.details[node.container] then
            load_container(node.container, node.id)
        end
    end
    M.render()
end

---Reload what is under the cursor, expanding it if collapsed; old lines stay
---visible until the new ones arrive:
--- - a container or any of its detail lines → that container's `docker inspect`
--- - a section header or another line in it → the whole section
function M.refresh_node()
    local node = node_under_cursor()
    local section_id = node and node.section
    if not section_id or not state.tree then
        return
    end
    if node.container then
        local item = state.tree:get_node(node.owner or node.id) --[[@as docker.TreeNode|nil]]
        if item then
            if not item:is_expanded() then
                item:expand()
                state.expanded[item.id] = true
                M.render()
            end
            state.details[node.container] = nil
            load_container(node.container, item.id)
        end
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

local render_pending = false

---Coalesce redraws: any number of requests in one event-loop turn cause a single
---render (used by spinner frames, which would otherwise render once per spinner).
function M.request_render()
    if render_pending then
        return
    end
    render_pending = true
    vim.schedule(function()
        render_pending = false
        M.render()
    end)
end

return M
