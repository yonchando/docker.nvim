---Async wrapper around the docker CLI.

local M = {}

---@class docker.CliResult
---@field ok boolean
---@field items table[] Decoded JSON objects (one per output line)
---@field err? string Error message when `ok` is false

---Run `docker <args>` without blocking. `cb` is called on the main loop
---(wrapped in vim.schedule), so it may touch buffers and windows.
---TODO(step 6): implement with vim.system + JSON-lines parsing.
---@param args string[] e.g. { "ps", "-a", "--format", "{{json .}}" }
---@param cb fun(result: docker.CliResult)
---@return vim.SystemObj|nil job Handle for cancelling
function M.run(args, cb)
    local _ = args
    vim.schedule(function()
        cb({ ok = false, items = {}, err = "docker.cli.run: not implemented yet" })
    end)
    return nil
end

return M
