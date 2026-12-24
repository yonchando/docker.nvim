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
local function press(key, name)
    local r = row(name or NAME)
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

-- shell
local function sh_count() -- `sh` processes started by `docker exec` (parent outside the container: PPID 0)
    local r = vim.system({ "docker", "top", NAME, "-eo", "pid,args" }, { text = true }):wait()
    local n = 0
    for l in r.stdout:gmatch("[^\n]+") do if l:match("^%s*%d+%s+sh%s*$") then n = n + 1 end end
    return n
end
local function open_shell()
    press("T")
    local b = vim.api.nvim_get_current_buf()
    vim.wait(5000, function() return sh_count() == 1 end, 100)
    return b, vim.b[b].terminal_job_id
end
local sb, sj = open_shell()
vim.wait(5000, function() return vim.api.nvim_buf_get_lines(sb, 0, 1, false)[1]:find("#", 1, true) ~= nil end) -- prompt
vim.wait(300) -- busybox sh asks for the cursor position first and drops input typed meanwhile
vim.fn.chansend(sj, "echo in-$((40+2)); test -t 0 && echo tty-ok\n")
local function stext() return table.concat(vim.api.nvim_buf_get_lines(sb, 0, -1, false), "\n") end
vim.wait(5000, function() return stext():find("\ntty-ok", 1, true) ~= nil end)
check("T runs sh in the container with a tty", stext():find("in-42", 1, true) ~= nil and stext():find("\ntty-ok", 1, true) ~= nil, stext())
vim.fn.chansend(sj, "exit\n")
vim.wait(5000, function() return not vim.api.nvim_buf_is_valid(sb) and sh_count() == 0 end, 100)
check("exit closes the shell split", not vim.api.nvim_buf_is_valid(sb) and sh_count() == 0)
sb = open_shell() -- no wait for the prompt: q must also work on a shell that is still starting
local before = sh_count()
vim.cmd("stopinsert"); vim.api.nvim_feedkeys("q", "x", false)
vim.wait(5000, function() return not vim.api.nvim_buf_is_valid(sb) and sh_count() == 0 end, 100)
check("q leaves no shell behind in the container", before == 1 and not vim.api.nvim_buf_is_valid(sb) and sh_count() == 0, before .. " -> " .. sh_count())
press("x"); check("x -> exited", docker_state() == "exited" and lines()[row(NAME)]:find("\u{f0159}", 1, true) ~= nil, vim.inspect(lines()[row(NAME)]))
press("r"); check("r -> running", docker_state() == "running")
press("d"); check("d (running, confirmed) -> removed", docker_state() == "gone" and row(NAME) == nil)

-- image: a throwaway tag on nginx:alpine, so rmi only untags
local IMAGE = "docker-nvim-test:rmi"
local function image_exists(ref)
    return vim.system({ "docker", "image", "inspect", ref }):wait().code == 0
end
local _, iw = panel.handles(); vim.api.nvim_set_current_win(iw)
vim.api.nvim_win_set_cursor(iw, { row("Images"), 0 }); vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false); idle()
check("test image tag listed", row(IMAGE) ~= nil and image_exists(IMAGE))
press("d", IMAGE); check("d on an image -> only that tag removed", row(IMAGE) == nil and not image_exists(IMAGE) and image_exists("nginx:alpine"))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
