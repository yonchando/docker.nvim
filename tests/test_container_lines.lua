local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local spec = require("docker.sections").specs.containers
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local RUN, EXIT, PAUSE, OTHER = "\u{f05e0}", "\u{f0159}", "\u{f03e6}", "\u{f0766}"
local cases = { running = { RUN, "DockerRunning" }, exited = { EXIT, "DockerExited" }, dead = { EXIT, "DockerExited" },
    paused = { PAUSE, "DockerPaused" }, restarting = { PAUSE, "DockerPaused" }, created = { OTHER, "DockerCreated" },
    removing = { OTHER, "DockerCreated" } }
for state, want in pairs(cases) do
    local icon, hl = spec.item_icon({ State = state })
    check("item_icon " .. state, icon == want[1] and hl == want[2])
end
local icon, hl = spec.item_icon({}); check("item_icon missing State -> outline", icon == OTHER and hl == "DockerCreated")
check("item_detail empty -> nil", spec.item_detail({ Status = "" }) == nil and spec.item_detail({}) == nil)
check("format_item -> name only", spec.format_item({ Names = "web", Image = "nginx", Status = "Up" }) == "web")

-- real docker
local out = vim.system({ "docker", "ps", "-a", "--format", "{{.State}}|{{.Names}}|{{.Status}}|{{.Image}}" }, { text = true }):wait().stdout
local want = {}
for l in out:gmatch("[^\n]+") do local st, name, status, image = l:match("^(.-)|(.-)|(.-)|(.*)$"); want[name] = { st, status, image } end
vim.cmd("edit README.md"); vim.cmd("Docker")
local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local r; for i, l in ipairs(lines()) do if l:find("Containers", 1, true) then r = i end end
vim.api.nvim_win_set_cursor(w, { r, 0 }); vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
vim.wait(15000, function() return not tree.is_loading("section:containers") end, 10)
local ls, n, i = lines(), 0, r + 1
local buf = panel.handles()
while ls[i] and ls[i]:sub(1, 2) == "  " do
    local l = ls[i]
    local icon_, name, status = l:match("^  ▸ (%S+) (%S+) %((.*)%)$")
    local exp = name and want[name]
    local exp_icon = exp and (exp[1] == "running" and RUN or (exp[1] == "exited" or exp[1] == "dead") and EXIT or nil)
    check("line " .. tostring(name), exp and icon_ == exp_icon and status == exp[2] and not l:find(exp[3], 1, true), vim.inspect(l))
    local groups = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, { i - 1, 0 }, { i - 1, -1 }, { details = true })) do groups[m[4].hl_group] = true end
    check("  highlights icon + grey detail", groups[exp and exp[1] == "running" and "DockerRunning" or "DockerExited"] and groups.DockerDetail)
    n = n + 1; i = i + 1
end
check("all " .. vim.tbl_count(want) .. " containers listed", n == vim.tbl_count(want))
local ri; for k, l in ipairs(lines()) do if l:find("Images", 1, true) then ri = k end end
vim.api.nvim_win_set_cursor(w, { ri, 0 }); vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
vim.wait(15000, function() return not tree.is_loading("section:images") end, 10)
check("images lines: icon name:tag (size)", lines()[ri + 1]:match("^    %S+ %S+:%S+ %(%S+%)$") ~= nil, vim.inspect(lines()[ri + 1]))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
