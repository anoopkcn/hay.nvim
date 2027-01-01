vim.opt.runtimepath:prepend(vim.fn.getcwd())
local hay = require("hay")
local picker = require("hay.picker")
local session = require("hay.session")
local cwd = assert(arg[1], "Pass a source directory")
local first, final, close
local open = picker.open
local start = session.start

function picker.open(actions, ...)
    close = actions.cancel
    local ui = open(actions, ...)
    local render = ui.render
    ui.render = function(paths, ...)
        render(paths, ...)
        assert(#paths > 0, "Use a directory with visible files")
        first = first or vim.uv.hrtime()
    end
    return ui
end

function session.start(kind, options, client)
    local receive = client.results
    client.results = function(paths, done, message)
        receive(paths, done, message)
        if done then final = vim.uv.hrtime() end
    end
    return start(kind, options, client)
end

local function measure(reopen)
    first, final = nil, nil
    local before = vim.uv.hrtime()
    hay.find_files({ cwd = cwd, fuzzy = true })
    if reopen then assert(first, "Hay must support --session --json") end
    assert(vim.wait(10000, function() return final ~= nil end, 1), "Timed out waiting for files")
    close()
    return (first - before) / 1e6, (final - before) / 1e6
end

local cold, cached, refresh = {}, {}, {}
for i = 1, 15 do
    cold[i] = measure(false)
    cached[i], refresh[i] = measure(true)
    hay.stop()
end
table.sort(cold)
table.sort(cached)
table.sort(refresh)
print("Median milliseconds from find_files() to results over 15 runs")
print(("Fresh process %8.3f    Reopened %8.3f    Refresh complete %8.3f"):format(cold[8], cached[8], refresh[8]))
