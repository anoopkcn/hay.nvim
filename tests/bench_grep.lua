local api = vim.api
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local hay = require("hay")
local cwd = assert(arg[1], "Pass a source directory and one or more queries")
assert(arg[2], "Pass at least one query")

local function measure(query)
    hay.grep({ cwd = cwd, literal = true })
    local input = api.nvim_get_current_buf()
    local list
    for _, win in ipairs(api.nvim_list_wins()) do
        if not api.nvim_win_get_config(win).focusable then list = api.nvim_win_get_buf(win) end
    end
    local finish
    api.nvim_buf_attach(assert(list), false, {
        on_lines = function()
            vim.schedule(function() finish = vim.uv.hrtime() end)
        end,
    })
    local function wait()
        assert(vim.wait(10000, function() return finish ~= nil end, 1), "Timed out waiting for grep")
    end
    local function send(text)
        finish = nil
        local start = vim.uv.hrtime()
        api.nvim_buf_set_lines(input, 0, -1, false, { text })
        api.nvim_exec_autocmds("TextChangedI", { buffer = input })
        wait()
        return (finish - start) / 1e6
    end
    wait()
    local prefix = vim.fn.strcharpart(query, 0, vim.fn.strchars(query) - 1)
    send(prefix)
    local last = send(query)
    local rows = api.nvim_buf_get_lines(list, 0, -1, false)
    assert(rows[1]:find(":%d+:%d+  "), "Use queries with matches")
    send(prefix)
    local repeated = send(query)
    assert(vim.deep_equal(rows, api.nvim_buf_get_lines(list, 0, -1, false)))
    hay.stop()
    return last, repeated
end

print("Median milliseconds to update the result buffer over 9 runs")
print("Query                     Last key     Revisit")
for i = 2, #arg do
    local query = arg[i]
    assert(vim.fn.strchars(query) >= 2, "Use at least two characters")
    local last, repeated = {}, {}
    for j = 1, 9 do last[j], repeated[j] = measure(query) end
    table.sort(last)
    table.sort(repeated)
    print(("%-24s %9.3f %11.3f"):format(query, last[5], repeated[5]))
end
