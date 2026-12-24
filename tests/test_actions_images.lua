-- d on images: docker rmi by tag, visual range, mixed selections.
local panel = require("docker.ui.panel")
local tree = require("docker.ui.tree")
local actions = require("docker.actions")
local spinner = require("docker.ui.spinner")
local cli = require("docker.cli")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
local CONTAINERS = { { ID = "ccc111", Names = "web", State = "exited", Status = "Exited (0)" } }
local IMAGES = {
    { ID = "aaa111", Repository = "app", Tag = "v1", Size = "1MB" },
    { ID = "aaa111", Repository = "app", Tag = "v2", Size = "1MB" }, -- same image, second tag
    { ID = "bbb222", Repository = "<none>", Tag = "<none>", Size = "2MB" },
    { ID = "ddd333", Repository = "localhost:5000/pg", Tag = "<none>", Size = "3MB" },
}
local acts, lists, fail_id, delay = {}, {}, nil, 20
cli.run = function(args, cb)
    local verb = args[1]
    local list = ({ ps = true, images = true, volume = true, network = true })[verb]
    table.insert(list and lists or acts, table.concat(args, " "))
    local result = { ok = true, items = {} }
    if verb == "ps" then result.items = vim.deepcopy(CONTAINERS)
    elseif verb == "images" then result.items = vim.deepcopy(IMAGES)
    elseif not list and args[#args] == fail_id then result = { ok = false, items = {}, err = "image is in use" } end
    vim.defer_fn(function() cb(result) end, list and 0 or delay)
    return { kill = function() end }
end
local notes = {}
vim.notify = function(m, l) table.insert(notes, { m, l }) end
local answer = 1
vim.fn.confirm = function(prompt) table.insert(notes, { "CONFIRM " .. prompt }); return answer end

local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(pat) for i, l in ipairs(lines()) do if l:find(pat, 1, true) then return i end end end
local function feed(keys) vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false) end
local function idle()
    vim.wait(3000, function() return spinner.count() == 0 and #actions.busy_nodes() == 0 end, 5)
    vim.wait(30)
end
local function at(r)
    acts, lists, notes = {}, {}, {}
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
    vim.api.nvim_win_set_cursor(w, { r, 0 })
end
local function act(key, r) at(r); feed(key); idle() end
local function vact(key, from, to) act("V" .. (to > from and ((to - from) .. "j") or "") .. key, from) end
local function count(list, s) local n = 0; for _, v in ipairs(list) do if v == s then n = n + 1 end end; return n end
local LS = "images --format {{json .}}"

vim.cmd("Docker"); idle()
act("<CR>", row("Images")); act("<CR>", row("Containers"))

act("d", row("app:v1"))
check("d + Yes -> rmi by tag", vim.deep_equal(acts, { "rmi app:v1" }), vim.inspect(acts))
check("  prompt + INFO", #notes == 2 and notes[1][1] == "CONFIRM Remove image app:v1?" and notes[2][1] == "docker.nvim: removed app:v1"
    and notes[2][2] == vim.log.levels.INFO, vim.inspect(notes))
check("  reloads images only", vim.deep_equal(lists, { LS }), vim.inspect(lists))
act("d", row("app:v2"))
check("second tag of the same image -> its own tag", vim.deep_equal(acts, { "rmi app:v2" }), vim.inspect(acts))
answer = 2; act("d", row("app:v1")); answer = 1
check("d + No -> nothing", #acts == 0 and #notes == 1, vim.inspect({ acts, notes }))
act("d", row("<none>:<none>"))
check("untagged -> ID", vim.deep_equal(acts, { "rmi bbb222" }) and notes[1][1] == "CONFIRM Remove image bbb222?", vim.inspect({ acts, notes }))
act("d", row("localhost:5000/pg"))
check("repository without a tag -> ID", vim.deep_equal(acts, { "rmi ddd333" }), vim.inspect(acts))

fail_id = "app:v1"; act("d", row("app:v1"))
check("error is shown, no force", vim.deep_equal(acts, { "rmi app:v1" }) and notes[2][1] == "docker.nvim: rmi app:v1 failed: image is in use"
    and notes[2][2] == vim.log.levels.ERROR, vim.inspect({ acts, notes }))

vact("d", row("app:v1"), row("<none>:<none>")); fail_id = nil
check("V + d -> every selected image", vim.deep_equal(acts, { "rmi app:v1", "rmi app:v2", "rmi bbb222" }), vim.inspect(acts))
check("  one confirm, error + summary", #notes == 3 and notes[1][1] == "CONFIRM Remove 3 images (app:v1, app:v2, bbb222)?"
    and notes[2][2] == vim.log.levels.ERROR and notes[3][1] == "docker.nvim: removed app:v2, bbb222", vim.inspect(notes))
check("  images reloaded once, normal mode", count(lists, LS) == 1 and vim.fn.mode() == "n", vim.inspect(lists))

vact("d", row("web"), row("app:v2"))
check("mixed selection -> only the container", vim.deep_equal(acts, { "rm ccc111" }) and notes[1][1] == "CONFIRM Remove container web?", vim.inspect({ acts, notes }))

act("d", row("Images"))
check("d on a header -> warn", #acts == 0 and #notes == 1 and notes[1][1] == "docker.nvim: no container or image under the cursor"
    and notes[1][2] == vim.log.levels.WARN, vim.inspect(notes))
vact("d", row("Volumes"), row("Networks"))
check("V + d on headers -> warn", #acts == 0 and #notes == 1 and notes[1][1] == "docker.nvim: no container or image in the selection", vim.inspect(notes))
act("x", row("app:v1"))
check("x on an image still warns", #acts == 0 and notes[1][1] == "docker.nvim: no container under the cursor", vim.inspect(notes))

-- busy guard, and the spinner survives close + reopen
delay = 300
at(row("app:v1")); feed("d"); feed("d")
check("second d while busy runs nothing", vim.deep_equal(acts, { "rmi app:v1" }) and actions.is_busy("app:v1"), vim.inspect(acts))
vim.cmd("Docker"); vim.cmd("Docker"); vim.wait(50)
check("reopen restores the spinner", tree.is_loading("section:images:aaa111"), vim.inspect(actions.busy_nodes()))
idle()
check("  cleared afterwards", not tree.is_loading("section:images:aaa111") and not actions.is_busy("app:v1"))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
