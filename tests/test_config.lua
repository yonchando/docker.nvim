local c = require("docker.config")
local msgs = {}
vim.notify = function(m) table.insert(msgs, m) end
local function t(name, opts, check)
    msgs = {}
    local errs = c.setup(opts)
    local ok = check(c.options, errs)
    if not ok then FAILS = (FAILS or 0) + 1 end
    print((ok and "PASS " or "FAIL ") .. name .. "  errs=" .. #errs .. "  notified=" .. #msgs)
    if not ok then print(vim.inspect(c.options), vim.inspect(errs)) end
end
t("nil", nil, function(o, e) return #e == 0 and vim.deep_equal(o, c.defaults) end)
t("width", { width = 60 }, function(o, e) return #e == 0 and o.width == 60 and o.position == "right" end)
t("partial spinner keeps frames", { spinner = { interval = 50 } }, function(o, e) return #e == 0 and o.spinner.interval == 50 and #o.spinner.frames == 10 end)
t("frames replaced not merged", { spinner = { frames = { "a", "b" } } }, function(o, e) return #e == 0 and #o.spinner.frames == 2 end)
t("sections replaced not merged", { sections = { "images" } }, function(o, e) return #e == 0 and vim.deep_equal(o.sections, { "images" }) end)
t("bad width", { width = -3 }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("float width", { width = 10.5 }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("bad position", { position = "top" }, function(o, e) return #e == 1 and o.position == "right" end)
t("unknown section", { sections = { "pods" } }, function(o, e) return #e == 1 and #o.sections == 4 end)
t("dup section", { sections = { "images", "images" } }, function(o, e) return #e == 1 and #o.sections == 4 end)
t("empty sections", { sections = {} }, function(o, e) return #e == 1 and #o.sections == 4 end)
t("typo key", { widht = 50 }, function(o, e) return #e == 1 and e[1]:find("widht") ~= nil end)
t("nested typo", { spinner = { intervall = 5 } }, function(o, e) return #e == 1 and e[1]:find("spinner.intervall") ~= nil end)
t("not a table", "x", function(o, e) return #e == 1 and vim.deep_equal(o, c.defaults) end)
t("mixed valid+invalid", { width = 55, position = 1 }, function(o, e) return #e == 1 and o.width == 55 and o.position == "right" end)
t("defaults untouched", { sections = { "images" }, spinner = { frames = { "x" } } }, function() return #c.defaults.sections == 4 and #c.defaults.spinner.frames == 10 end)
t("pct 33%", { width = "33%" }, function(o, e) return #e == 0 and o.width == "33%" end)
t("pct 12.5%", { width = "12.5%" }, function(o, e) return #e == 0 and o.width == "12.5%" end)
t("pct 100%", { width = "100%" }, function(o, e) return #e == 0 and o.width == "100%" end)
t("bad '33'", { width = "33" }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("bad 0%", { width = "0%" }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("bad 150%", { width = "150%" }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("bad 0.3", { width = 0.3 }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("bad '-5%'", { width = "-5%" }, function(o, e) return #e == 1 and o.width == c.defaults.width end)
t("icon defaults codepoints", nil, function(o, e)
    local i = o.icons
    return #e == 0 and i.docker == "\u{f0868}" and i.help == "\u{f0625}" and i.collapsed == "▸" and i.expanded == "▾"
        and i.state.running == "\u{f05e0}" and i.state.exited == "\u{f0159}" and i.state.paused == "\u{f03e6}" and i.state.other == "\u{f0766}"
end)
t("partial icons keep defaults", { icons = { collapsed = ">" } }, function(o, e) return #e == 0 and o.icons.collapsed == ">" and o.icons.expanded == "▾" and o.icons.state.running == "\u{f05e0}" end)
t("empty icon allowed", { icons = { docker = "" } }, function(o, e) return #e == 0 and o.icons.docker == "" end)
t("non-string icon -> default", { icons = { state = { running = 1 } } }, function(o, e) return #e == 1 and o.icons.state.running == "\u{f05e0}" end)
t("unknown icon key", { icons = { foo = "x" } }, function(o, e) return #e == 1 and e[1]:find("icons.foo", 1, true) ~= nil end)
t("unknown state key", { icons = { state = { stopped = "x" } } }, function(o, e) return #e == 1 and e[1]:find("icons.state.stopped", 1, true) ~= nil end)
t("console defaults", {}, function(o, e) return #e == 0 and o.console.enabled == true and o.console.height == 12 end)
t("console off", { console = { enabled = false } }, function(o, e) return #e == 0 and o.console.enabled == false and o.console.height == 12 end)
t("console bad", { console = { enabled = "yes", height = 0 } }, function(o, e) return #e == 2 and o.console.enabled == true and o.console.height == 12 end)
msgs = {}; c.setup({ width = 0, position = "up" }); print(msgs[1])

print((FAILS or 0) == 0 and "ALL PASS" or (FAILS .. " FAILED"))
