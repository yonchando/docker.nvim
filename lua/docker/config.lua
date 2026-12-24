---Configuration defaults, merging and validation.

local M = {}

---@class docker.SpinnerConfig
---@field frames? string[] Animation frames shown while a docker command runs
---@field interval? integer Milliseconds between frames

---@class docker.StateIconsConfig
---@field running? string Running container / image in use (default 󰗠 nf-md-check_circle)
---@field exited? string Exited or dead container (default 󰅙 nf-md-close_circle)
---@field paused? string Paused or restarting container (default 󰏦 nf-md-pause_circle)
---@field other? string Created/other container, unused image (default 󰝦 nf-md-circle_outline)

---@class docker.IconsConfig
---@field docker? string Title icon (default 󰡨 nf-md-docker)
---@field help? string Help hint icon (default 󰘥 nf-md-help)
---@field collapsed? string Collapsed node (default ▸)
---@field expanded? string Expanded node (default ▾)
---@field state? docker.StateIconsConfig

---@class docker.ConsoleConfig
---@field enabled? boolean Open the bottom console split when a container starts / a service comes up
---@field height? integer Console split height in lines

---@class docker.LogsConfig
---@field height? integer Logs split height in lines (default 15)
---@field tail? integer Lines of history before following (default 200; 0 = only new lines)

---@class docker.ShellConfig
---@field height? integer Shell split height in lines (default 15)

---@class docker.Config
---@field width? integer|string Panel width: columns, or a percentage of the editor ("33%")
---@field position? "right"|"left" Panel side
---@field spinner? docker.SpinnerConfig
---@field sections? string[] Section ids, in display order
---@field load_on_open? boolean Load every section when the panel opens (default true); false = load on expand only
---@field logs? docker.LogsConfig Container logs split (`l` in the panel)
---@field shell? docker.ShellConfig Container shell split (`T` in the panel)
---@field console? docker.ConsoleConfig Bottom output split for start / compose up
---@field reuse_seconds? integer On open, skip sections loaded less than this many seconds ago (0 = always reload)
---@field icons? docker.IconsConfig Icons; "" hides one. Defaults need a Nerd Font

---Section ids the plugin knows how to render.
M.known_sections = { "containers", "images", "volumes", "networks" }

---@type docker.Config
M.defaults = {
    width = 65,
    position = "right",
    spinner = {
        frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
        interval = 80,
    },
    sections = { "containers", "images", "volumes", "networks" },
    load_on_open = true,
    reuse_seconds = 10,
    logs = {
        height = 15,
        tail = 200,
    },
    shell = {
        height = 15,
    },
    console = {
        enabled = true,
        height = 12,
    },
    icons = {
        docker = "󰡨", -- nf-md-docker
        help = "󰘥", -- nf-md-help
        collapsed = "▸",
        expanded = "▾",
        state = {
            running = "󰗠", -- nf-md-check_circle: running container, image in use
            exited = "󰅙", -- nf-md-close_circle: exited/dead container
            paused = "󰏦", -- nf-md-pause_circle: paused/restarting container
            other = "󰝦", -- nf-md-circle_outline: created/other container, unused image
        },
    },
}

---Active options. Starts as a copy of the defaults so `:Docker` works without `setup()`.
---@type docker.Config
M.options = vim.deepcopy(M.defaults)

---Validation errors from the last `setup()` call (shown by `:checkhealth docker`).
---@type string[]
M.errors = {}

---@param v any
---@return boolean
local function is_pos_int(v)
    return type(v) == "number" and v > 0 and v % 1 == 0
end

---@param v any
---@return boolean
local function is_nonneg_int(v)
    return type(v) == "number" and v >= 0 and v % 1 == 0
end

---Columns (positive integer) or a percentage of the editor ("33%", "12.5%"), 0 < N <= 100.
---nui.split resolves the percentage against the editor width when the panel opens.
---@param v any
---@return boolean
local function is_width(v)
    if is_pos_int(v) then
        return true
    end
    if type(v) ~= "string" then
        return false
    end
    local n = tonumber(v:match("^(%d+%.?%d*)%%$"))
    return n ~= nil and n > 0 and n <= 100
end

---@param v any
---@return boolean
local function is_string_list(v)
    if type(v) ~= "table" or not vim.islist(v) or #v == 0 then
        return false
    end
    for _, s in ipairs(v) do
        if type(s) ~= "string" or s == "" then
            return false
        end
    end
    return true
end

---@param v any
---@return boolean, string|nil
local function check_sections(v)
    if not is_string_list(v) then
        return false, "a non-empty list of section ids"
    end
    local seen = {}
    for _, id in ipairs(v) do
        if not vim.tbl_contains(M.known_sections, id) then
            return false, string.format("known section ids (%s), got %q", table.concat(M.known_sections, ", "), id)
        end
        if seen[id] then
            return false, string.format("no duplicate section ids, got %q twice", id)
        end
        seen[id] = true
    end
    return true
end

---Option rules: dotted path → { check, expected }. `check` returns ok[, expected override].
---@type { path: string, check: fun(v: any): boolean, string|nil, expected: string }[]
local rules = {
    { path = "width", check = is_width, expected = 'a positive integer or a percentage string like "33%"' },
    {
        path = "position",
        check = function(v)
            return v == "right" or v == "left"
        end,
        expected = '"right" or "left"',
    },
    { path = "spinner.frames", check = is_string_list, expected = "a non-empty list of strings" },
    { path = "spinner.interval", check = is_pos_int, expected = "a positive integer (ms)" },
    { path = "sections", check = check_sections, expected = "a list of section ids" },
    {
        path = "load_on_open",
        check = function(v)
            return type(v) == "boolean"
        end,
        expected = "true or false",
    },
    { path = "reuse_seconds", check = is_nonneg_int, expected = "a non-negative integer (seconds)" },
    { path = "logs.height", check = is_pos_int, expected = "a positive integer (lines)" },
    { path = "logs.tail", check = is_nonneg_int, expected = "a non-negative integer (lines)" },
    { path = "shell.height", check = is_pos_int, expected = "a positive integer (lines)" },
    {
        path = "console.enabled",
        check = function(v)
            return type(v) == "boolean"
        end,
        expected = "true or false",
    },
    { path = "console.height", check = is_pos_int, expected = "a positive integer (lines)" },
}

---Every icon must be a string ("" hides it).
for _, path in ipairs({
    "icons.docker",
    "icons.help",
    "icons.collapsed",
    "icons.expanded",
    "icons.state.running",
    "icons.state.exited",
    "icons.state.paused",
    "icons.state.other",
}) do
    table.insert(rules, {
        path = path,
        check = function(v)
            return type(v) == "string"
        end,
        expected = 'a string ("" hides the icon)',
    })
end

---List-valued options are replaced as a whole, never merged index by index.
local list_paths = { "spinner.frames", "sections" }

---@param tbl table
---@param path string
---@return any
local function get(tbl, path)
    local cur = tbl
    for key in path:gmatch("[^.]+") do
        if type(cur) ~= "table" then
            return nil
        end
        cur = cur[key]
    end
    return cur
end

---@param tbl table
---@param path string
---@param value any
local function set(tbl, path, value)
    local keys = vim.split(path, ".", { plain = true })
    local cur = tbl
    for i = 1, #keys - 1 do
        if type(cur[keys[i]]) ~= "table" then
            cur[keys[i]] = {}
        end
        cur = cur[keys[i]]
    end
    cur[keys[#keys]] = value
end

---Report unknown keys (likely typos) at every level of the defaults table.
---@param user table
---@param defaults table
---@param prefix string
---@param errors string[]
local function check_unknown(user, defaults, prefix, errors)
    for key, value in pairs(user) do
        local path = prefix .. tostring(key)
        local default = defaults[key]
        if default == nil then
            table.insert(errors, string.format("unknown option `%s`", path))
        elseif type(default) == "table" and not vim.islist(default) and type(value) == "table" then
            check_unknown(value, default, path .. ".", errors)
        end
    end
end

---Merge user options over the defaults and validate them.
---Invalid values are reported in one notification and fall back to their default.
---@param opts? docker.Config
---@return string[] errors Validation messages (empty when everything is valid)
function M.setup(opts)
    local errors = {}

    if opts ~= nil and type(opts) ~= "table" then
        table.insert(errors, string.format("setup() expects a table, got %s", type(opts)))
        opts = nil
    end
    opts = opts or {}

    local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
    for _, path in ipairs(list_paths) do
        local user_value = get(opts, path)
        if user_value ~= nil then
            set(merged, path, vim.deepcopy(user_value))
        end
    end

    check_unknown(opts, M.defaults, "", errors)

    for _, rule in ipairs(rules) do
        local value = get(merged, rule.path)
        local ok, expected = rule.check(value)
        if not ok then
            table.insert(
                errors,
                string.format("`%s` must be %s, got %s", rule.path, expected or rule.expected, vim.inspect(value))
            )
            set(merged, rule.path, vim.deepcopy(get(M.defaults, rule.path)))
        end
    end

    M.options = merged
    M.errors = errors

    if #errors > 0 then
        vim.notify(
            "docker.nvim: invalid config (using defaults for these):\n- " .. table.concat(errors, "\n- "),
            vim.log.levels.WARN
        )
    end

    return errors
end

return M
