---Collapsible tree (nui.tree): section headers → items → container detail groups.

local M = {}

---Build the tree for a panel buffer.
---TODO(step 4): create NuiTree with one collapsed header node per section.
---@param bufnr integer
---@return NuiTree|nil
function M.create(bufnr)
    local _ = bufnr
    return nil
end

---Expand/collapse the node under the cursor; triggers loading on first expand.
---TODO(step 4/7)
function M.toggle_node()
end

---Re-fetch the section (or container) under the cursor.
---TODO(step 7)
function M.refresh_node()
end

---Redraw the tree into its buffer.
---TODO(step 4)
function M.render()
end

return M
