local __c = require("docker.config"); __c.defaults.load_on_open = false; __c.options.load_on_open = false -- pinned: tests the expand path
local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local spinner = require("docker.ui.spinner")
local spec = require("docker.sections").specs
local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local RUN, OTHER = "\u{f05e0}", "\u{f0766}"
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(pat) for i, l in ipairs(lines()) do if l:find(pat, 1, true) then return i end end end
local function press(key, r)
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    if r then vim.api.nvim_win_set_cursor(w, { r, 0 }) end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "x", false)
end
local function idle() vim.wait(15000, function() return spinner.count() == 0 end, 10) end
local function marks(r)
    local g = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks((panel.handles()), -1, { r - 1, 0 }, { r - 1, -1 }, { details = true })) do g[m[4].hl_group] = true end
    return g
end

-- unit
for c, want in pairs({ ["0"] = OTHER, ["2"] = RUN, ["N/A"] = OTHER }) do
    local icon, hl = spec.images.item_icon({ Containers = c })
    check("images item_icon Containers=" .. c, icon == want and hl == (want == RUN and "DockerRunning" or "DockerCreated"))
end
check("images item_icon Containers=nil", spec.images.item_icon({}) == OTHER)
check("images format/detail", spec.images.format_item({ Repository = "nginx", Tag = "alpine", Size = "103MB" }) == "nginx:alpine" and spec.images.item_detail({ Size = "103MB" }) == "103MB" and spec.images.item_detail({}) == nil)
local insp = require("docker.inspect")
check("inspect.parse image", insp.parse({ Config = { Image = "postgres" } }).image == "postgres" and insp.parse({}).image == nil and insp.parse({ Config = { Image = "" } }).image == nil)

-- defaults: images vs docker
vim.cmd("edit README.md"); vim.cmd("Docker")
press("<CR>", row("Images")); idle()
local want = {}
for l in vim.system({ "docker", "images", "--format", "{{.Repository}}:{{.Tag}}|{{.Size}}|{{.Containers}}" }, { text = true }):wait().stdout:gmatch("[^\n]+") do
    local name, size, c = l:match("^(.-)|(.-)|(.*)$"); want[name] = { size, (tonumber(c) or 0) > 0 }
end
local ri, n, used = row("Images"), 0, 0
local i = ri + 1
while lines()[i] and lines()[i]:sub(1, 2) == "  " do
    local l = lines()[i]
    local icon, name, size = l:match("^    (%S+) (%S+) %((.-)%)$")
    local w = want[name]
    local ok = w and size == w[1] and icon == (w[2] and RUN or OTHER)
    local g = marks(i)
    ok = ok and g[w[2] and "DockerRunning" or "DockerCreated"] and g.DockerDetail
    if not ok then check("image line " .. tostring(name), false, vim.inspect(l)) end
    if w and w[2] then used = used + 1 end
    n = n + 1; i = i + 1
end
check(string.format("all %d image lines match docker (%d in use)", n, used), n == vim.tbl_count(want) and used > 0)

-- Image line under a container
press("<CR>", row("Containers")); idle()
local rc = row("docker-env-otel-1"); press("<CR>", rc); idle()
check("Image line first under container", lines()[rc + 1] == "      Image: otel/opentelemetry-collector-contrib" and lines()[rc + 2]:find("Ports", 1, true) ~= nil, vim.inspect(lines()[rc + 1]))
check("Image: label highlighted DockerGroup", marks(rc + 1).DockerGroup)
local calls = {}
local real = cli.run
cli.run = function(args, ...) table.insert(calls, args[1]); return real(args, ...) end
press("R", rc + 1); idle(); cli.run = real
check("R on Image line re-inspects only that container", vim.deep_equal(calls, { "inspect" }), vim.inspect(calls))

-- custom icons
vim.cmd("Docker")
require("docker").setup({ icons = { docker = "D", help = "?", collapsed = "+", expanded = "-", state = { running = "R", exited = "X", paused = "P", other = "o" } } })
vim.cmd("Docker")
local l1 = lines()[1]
check("custom title icons", l1:sub(1, 8) == "D Docker" and l1:sub(-10) == "? Help <?>" and vim.fn.strdisplaywidth(l1) == 65, vim.inspect(l1))
local function top(name) for i, l in ipairs(lines()) do if l:match("^%S+ " .. name) then return i end end end
check("custom arrows", lines()[top("Containers")]:sub(1, 2) == "- " and lines()[top("Volumes")]:sub(1, 2) == "+ ", vim.inspect({ lines()[top("Containers")], lines()[top("Volumes")] }))
local otel_state = vim.trim(vim.system({ "docker", "inspect", "--type", "container", "--format", "{{.State.Status}}", "docker-env-otel-1" }, { text = true }):wait().stdout)
local want_icon = ({ running = "R", exited = "X", dead = "X", paused = "P", restarting = "P" })[otel_state] or "o"
check("custom state icon on container (" .. otel_state .. ")", lines()[row("docker-env-otel-1")]:find("^  %- " .. want_icon .. " docker%-env%-otel%-1") ~= nil, vim.inspect(lines()[row("docker-env-otel-1")]))
check("custom image icons", lines()[row("postgres:latest")]:find("^    R postgres:latest") ~= nil and lines()[row("nginx:alpine")]:find("^    o nginx:alpine") ~= nil)
vim.cmd("Docker"); require("docker").setup({ icons = { docker = "", help = "" } }); vim.cmd("Docker")
l1 = lines()[1]
check("empty icons hidden, title still full width", l1:sub(1, 6) == "Docker" and l1:sub(-8) == "Help <?>" and vim.fn.strdisplaywidth(l1) == 65, vim.inspect(l1))
vim.cmd("Docker"); require("docker").setup({ icons = { collapsed = ">>", expanded = "vv" } }); vim.cmd("Docker")
local ro = row("docker-env-otel-1")
check("wide arrows keep alignment", lines()[ro + 1]:find("^       Image: ") ~= nil and lines()[ro + 2]:find("^    >> Ports") ~= nil, vim.inspect({ lines()[ro + 1], lines()[ro + 2] }))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
