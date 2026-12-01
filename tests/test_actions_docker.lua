local panel = require("docker.ui.panel")
local spinner = require("docker.ui.spinner")
local fails = 0
local function check(name, cond, extra)
    if not cond then fails = fails + 1 end
    print((cond and "PASS " or "FAIL ") .. name .. (extra and ("  " .. extra) or ""))
end
vim.notify = function() end
vim.fn.confirm = function() return 1 end
local NAME = "docker-nvim-test"
local function lines() return vim.api.nvim_buf_get_lines((panel.handles()), 0, -1, false) end
local function row(pat) for i, l in ipairs(lines()) do if l:find(pat, 1, true) then return i end end end
local function idle() vim.wait(30000, function() return spinner.count() == 0 end, 20) end
local function press(key)
    local r = row(NAME)
    if not r then return false end
    local _, w = panel.handles(); vim.api.nvim_set_current_win(w); vim.api.nvim_win_set_cursor(w, { r, 0 })
    vim.api.nvim_feedkeys(key, "x", false); idle(); return true
end
local function docker_state()
    local r = vim.system({ "docker", "inspect", "--type", "container", "--format", "{{.State.Status}}", NAME }, { text = true }):wait()
    return r.code == 0 and vim.trim(r.stdout) or "gone"
end
vim.cmd("Docker"); idle()
local _, w = panel.handles(); vim.api.nvim_set_current_win(w)
vim.api.nvim_win_set_cursor(w, { row("Containers"), 0 }); vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false); idle()
check("test container listed as created", row(NAME) ~= nil and docker_state() == "created", vim.inspect(row(NAME) and lines()[row(NAME)]))
press("s"); check("s -> running", docker_state() == "running" and lines()[row(NAME)]:find("\u{f05e0}", 1, true) ~= nil, vim.inspect(lines()[row(NAME)]))
vim.wait(1500)
vim.cmd("wincmd t"); press("l")
local lb = vim.api.nvim_get_current_buf()
vim.wait(5000, function() return table.concat(vim.api.nvim_buf_get_lines(lb, 0, -1, false), "\n"):find("nginx", 1, true) ~= nil end)
check("l shows real nginx logs", vim.bo[lb].buftype == "terminal" and table.concat(vim.api.nvim_buf_get_lines(lb, 0, -1, false), "\n"):find("nginx", 1, true) ~= nil)
vim.cmd("stopinsert"); vim.api.nvim_feedkeys("q", "x", false); vim.wait(200)
check("logs closed", not vim.api.nvim_buf_is_valid(lb))
press("x"); check("x -> exited", docker_state() == "exited" and lines()[row(NAME)]:find("\u{f0159}", 1, true) ~= nil, vim.inspect(lines()[row(NAME)]))
press("r"); check("r -> running", docker_state() == "running")
press("d"); check("d (running, confirmed) -> removed", docker_state() == "gone" and row(NAME) == nil)
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
