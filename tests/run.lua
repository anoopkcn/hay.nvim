local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/src", "p")
root = assert(vim.uv.fs_realpath(root))
local function write(path, content)
    assert(vim.fn.writefile({ content }, root .. "/" .. path) == 0)
end

local special = "src/café #100% | quit.txt"
write(special, "special")
write("src/alpha.lua", "alpha")
write("src/alphabet.lua", "alphabet")
write("pick", "first")
write("picks", "second")
write("pick #100% | quit", "third")
write(".gitignore", "excluded.lua")
write("excluded.lua", "ignored")
for i = 1, 150 do write("many" .. i .. ("x"):rep(100), "") end

vim.fn.mkdir(root .. "/large")
local function write_log(text)
    assert(vim.fn.writefile({ text, ("x"):rep(1024 * 1024) }, root .. "/large/log") == 0)
end
write_log("before")
local log_settled_at = vim.uv.hrtime() + 1e9

local function probe(request)
    local reply = vim.system({ "hay", "--session", "--json" }, { cwd = root, stdin = vim.json.encode(request) .. "\n" }):wait()
    return vim.json.decode(vim.trim(reply.stdout):match("[^\n]+$"))
end
local total = probe({ id = 1, mode = "files" }).total
local uncached = probe({ id = 1, mode = "grep", query = "alpha", grep_memory = 0 })
local count = uncached.total or uncached.count

local state = vim.fn.tempname()
local function launch(state_home)
    local channel = vim.fn.jobstart({ vim.v.progpath, "--headless", "--embed", "-u", "NONE", "-i", "NONE", "-n" }, {
        rpc = true,
        env = { XDG_STATE_HOME = state_home },
    })
    assert(channel > 0)
    return channel
end
local editor = launch(state)

local function run(code, ...)
    return vim.rpcrequest(editor, "nvim_exec_lua", code, { ... })
end

local function input(keys)
    vim.rpcrequest(editor, "nvim_input", keys)
end

local function expect(condition)
    local ok = vim.wait(3000, function() return run("return " .. condition) end, 5)
    assert(ok, condition .. "\n" .. run([[return vim.fn.execute("messages")]]))
end

local function test()
    local function check_target(path)
        local args = run("return vim.api.nvim_get_chan_info(hay_job()).argv")
        assert(args[2] == "--glob" and args[3] == path)
    end

    run([[
        local plugin, root = ...
        vim.opt.runtimepath:prepend(plugin)
        vim.cmd.vsplit()
        vim.cmd.lcd(vim.fn.fnameescape(root))
        origin = vim.api.nvim_get_current_win()
        vim.g.mapleader = " "
        vim.keymap.set("n", "<leader>ff", function() require("hay").find_files() end)
        vim.keymap.set("n", "<leader>fg", function() require("hay").grep() end)
        vim.keymap.set("n", "<leader>fw", function()
            require("hay").grep({ query = vim.fn.expand("<cword>") })
        end)
        vim.keymap.set("n", "<leader>fW", function()
            require("hay").grep({ query = vim.fn.expand("<cWORD>") })
        end)

        function hay_jobs()
            local jobs = {}
            for _, channel in ipairs(vim.api.nvim_list_chans()) do
                if channel.stream == "job" then jobs[#jobs + 1] = channel.id end
            end
            table.sort(jobs)
            return jobs
        end

        function hay_job()
            return hay_jobs()[1]
        end

        function title()
            local parts = vim.api.nvim_win_get_config(0).title
            return parts and parts[1][1] or ""
        end

        function mode_flag()
            return title():match("^ (%-%a)")
        end

        function counts()
            return title():match("^ %-%a, (.*) $") or ""
        end

        function prompt_row()
            vim.cmd.redraw()
            local config = vim.api.nvim_win_get_config(0)
            local row = {}
            for col = 1, config.width do row[col] = vim.fn.screenstring(config.row + 2, config.col + 1 + col) end
            return vim.trim(table.concat(row))
        end

        function results()
            for _, win in ipairs(vim.api.nvim_list_wins()) do
                if not vim.api.nvim_win_get_config(win).focusable then
                    local buf = vim.api.nvim_win_get_buf(win)
                    result_buf = buf
                    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
                end
            end
            return {}
        end

        function selected()
            for _, win in ipairs(vim.api.nvim_list_wins()) do
                if not vim.api.nvim_win_get_config(win).focusable then
                    return vim.api.nvim_win_get_cursor(win)[1]
                end
            end
        end

        function press(key)
            vim.fn.maparg(key, "i", false, true).callback()
        end

        function closed()
            return vim.fn.mode() == "n" and vim.api.nvim_get_current_win() == origin
                and #vim.api.nvim_list_wins() == 2
        end

        function listed(name)
            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                if vim.bo[buf].buflisted and vim.api.nvim_buf_get_name(buf) == root .. "/" .. name then
                    return true
                end
            end
            return false
        end
    ]], vim.fn.getcwd(), root)

    input(" ff")
    expect('vim.fn.mode() == "i" and mode_flag() == "-z" and #results() == 128 and counts() == "' .. (total or "128+") .. ' matches"')
    local files = assert(run("return hay_job()"))
    check_target(".")
    local prompt, list = unpack(run("return { vim.api.nvim_get_current_buf(), result_buf }"))
    run('require("hay").grep({ query = "alpha", memory = 0 })')
    expect('mode_flag() == "-l" and #results() == 2 and results()[1]:find(":1:1  alpha", 1, true)')
    assert(vim.deep_equal({ files }, run("return hay_jobs()")))
    expect('title() == " -l, 2 matches " and prompt_row() == "❯ alpha"')
    assert(run('press("<M-Tab>") return mode_flag()') == "-e")
    expect('title() == " -e, 2 matches "')
    assert(run('press("<M-Tab>") press("<M-Tab>") return mode_flag()') == "-l")
    expect('title() == " -l, 2 matches "')
    input("<C-u>Alpha")
    expect('vim.trim(results()[1]) == "No matches" and title() == " -l "')
    run('require("hay").grep({ query = "apha", fuzzy = true })')
    expect('mode_flag() == "-z" and #results() == 2')
    run('require("hay").grep()')
    expect('mode_flag() == "-l" and vim.trim(results()[1] or "") == "Type to grep"')
    assert(run('require("hay").find_files() return #results()') == 128)
    assert(vim.deep_equal({ files }, run("return hay_jobs()")))
    input("alpha")
    expect('#results() == 2 and results()[1]:find("alpha.lua", 1, true) ~= nil')
    input("<Down><C-p><C-n><Up><C-n><CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "alphabet"')

    assert(run("return hay_job()") == files)
    assert(run('require("hay").find_files() return #results()') == 128)
    assert(run("return vim.api.nvim_get_current_buf()") == prompt)
    assert(run("return result_buf") == list)
    assert(run('return vim.api.nvim_get_current_line() == ""'))
    input("alpha")
    expect("#results() == 2")
    input("<C-u>café<CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "special"')
    assert(run("return vim.api.nvim_buf_get_name(0)") == root .. "/" .. special)

    input(" ffalpha<Down><CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "alphabet"')

    input(" ffexcluded<CR>")
    expect('vim.trim(results()[1] or "") == "No matches"')
    input("<C-u>alpha<CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "alpha"')

    for _, key in ipairs({ "<Esc>", "<C-c>" }) do
        input(" ffmany")
        expect('#results() == 128 and results()[128]:match("many%d+x+$") ~= nil')
        input(key)
        expect('closed() and vim.api.nvim_get_current_line() == "alpha"')
    end

    input(" ff")
    expect("#results() == 128")
    run("vim.api.nvim_set_current_win(origin)")
    expect("closed()")

    input(" ffpick<Tab><Tab>")
    expect('results()[1] == "+ pick" and results()[2] == "+ picks" and title() == " -z, 3 matches, 2 marked "')
    input("<Up><S-Tab>")
    expect('results()[1] == "+ pick" and results()[2] == "  picks"')
    input("<C-u>excluded")
    expect('vim.trim(results()[1] or "") == "No matches" and title() == " -z, 1 marked "')
    input("<C-u>pick")
    expect('results()[1] == "+ pick"')
    input("<Esc>")
    expect('closed() and not listed("pick") and not listed("picks")')

    input(" ffpicks<Tab><C-u>pick #<Tab><C-u>excluded<CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "second"')
    assert(run([[return listed("pick #100% | quit") and not listed("pick")]]))

    input(" ffpick<Tab><Up><S-Tab><Down><CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "second"')
    assert(not run([[return listed("pick")]]))

    input(" ffpick #<Tab><C-u>alpha<Tab><C-u>excluded<C-q>")
    expect('vim.fn.mode() == "n" and vim.bo.buftype == "quickfix"')
    assert(run([[
        local dir = ...
        local list = vim.fn.getqflist()
        return #list == 2 and vim.api.nvim_buf_get_name(list[1].bufnr) == dir .. "/pick #100% | quit"
            and vim.api.nvim_buf_get_name(list[2].bufnr) == dir .. "/src/alpha.lua"
    ]], root))
    run("vim.cmd.cclose()")
    expect('closed() and vim.api.nvim_get_current_line() == "second"')
    input(" ffexcluded<C-q>")
    expect('vim.trim(results()[1] or "") == "No matches" and #vim.fn.getqflist() == 2')
    input("<C-u>alpha<Down><C-q>")
    expect('vim.bo.buftype == "quickfix" and #vim.fn.getqflist() == 1')
    assert(run("return vim.api.nvim_buf_get_name(vim.fn.getqflist()[1].bufnr)") == root .. "/src/alphabet.lua")
    run("vim.cmd.cclose()")
    expect("closed()")

    write("new-file", "new")
    input(" ffnewfile<CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "new"')
    assert(run("return hay_job()") == files)
    assert(vim.fn.rename(root .. "/new-file", root .. "/renamed-path") == 0)
    input(" ffnewfile<CR>")
    expect('vim.trim(results()[1] or "") == "No matches"')
    input("<C-u>renamedpath")
    expect('vim.trim(results()[1] or "") == "renamed-path"')
    input("<Esc>")
    expect("closed()")
    assert(vim.fn.delete(root .. "/renamed-path") == 0)
    input(" ffrenamedpath")
    expect('vim.trim(results()[1] or "") == "No matches"')
    assert(run("return hay_job()") == files)
    run("vim.fn.jobstop(hay_job())")
    expect("hay_job() and hay_job() ~= " .. files)
    input("<C-u>alpha")
    expect("#results() == 2")
    input("<Esc>")
    expect("closed()")
    local recovered = assert(run("return hay_job()"))
    run('require("hay").find_files({ cwd = ..., query = "alpha" })', root .. "/src")
    expect('#results() == 2 and vim.trim(results()[1]) == "alpha.lua"')
    assert(run("return hay_job()") ~= recovered)
    assert(run("return not vim.api.nvim_buf_is_valid(" .. prompt .. ") and not vim.api.nvim_buf_is_valid(" .. list .. ")"))
    input("<Esc>")
    expect("closed()")
    vim.fn.mkdir(root .. "/refresh")
    write("refresh/one", "one")
    write("refresh/two", "two")
    run('require("hay").find_files({ cwd = ... })', root .. "/refresh")
    expect("#results() == 2")
    local first = run("return vim.trim(results()[1])")
    local second = run("return vim.trim(results()[2])")
    input("<Esc>")
    expect("closed()")
    assert(vim.fn.delete(root .. "/refresh/" .. first) == 0)
    assert(run([[
        require("hay").find_files({ cwd = ... })
        local cached = vim.trim(results()[1])
        vim.fn.maparg("<CR>", "i", false, true).callback()
        return cached
    ]], root .. "/refresh") == first)
    expect('vim.fn.mode() == "i" and #results() == 1 and vim.trim(results()[1]) == "' .. second .. '"')
    input("<Esc>")
    expect("closed()")
    local idle = assert(run("return hay_job()"))
    run("vim.fn.jobstop(hay_job())")
    expect("not hay_job()")
    run('require("hay").find_files({ no_ignore = true, query = "excluded" })')
    expect('vim.trim(results()[1] or "") == "excluded.lua"')
    assert(run("return hay_job()") ~= idle)
    input("<Esc>")
    expect("closed()")
    local unfiltered = assert(run("return hay_job()"))
    run('require("hay").find_files({ hidden = true, query = "gitignore" })')
    expect('vim.trim(results()[1] or "") == ".gitignore"')
    local hidden = assert(run("return hay_job()"))
    assert(hidden ~= unfiltered)
    run('require("hay").grep({ hidden = true })')
    expect('vim.fn.mode() == "i"')
    input("special")
    expect('results()[1] and results()[1]:find(":1:1  special", 1, true)')
    assert(vim.deep_equal({ hidden }, run("return hay_jobs()")))
    run('require("hay").find_files({ hidden = true, no_ignore = false, query = "alpha" })')
    expect('#results() == 2 and vim.trim(results()[1]) == "src/alpha.lua"')
    assert(vim.deep_equal({ hidden }, run("return hay_jobs()")))
    run('vim.api.nvim_exec_autocmds("VimResized", {})')
    input("<Esc>")
    expect("closed()")
    run("vim.api.nvim_buf_delete(result_buf, { force = true })")
    run('require("hay").find_files({ hidden = true, query = "gitignore" })')
    expect('vim.trim(results()[1] or "") == ".gitignore"')
    assert(run("return hay_job()") == hidden)
    run('require("hay").stop()')
    expect("closed() and not hay_job()")
    assert(vim.fn.writefile({ "header", "  readConfig(value)" }, root .. "/src/target.lua") == 0)
    input(" fgrdcfg")
    expect('mode_flag() == "-l" and vim.trim(results()[1] or "") == "No matches"')
    input("<M-Tab><M-Tab><CR>")
    expect('vim.fn.mode() == "n" and vim.api.nvim_get_current_line() == "  readConfig(value)"')
    assert(run("return vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 2, 2 })"))
    local job = assert(run("return hay_job()"))
    input(" fftarget")
    expect('#results() == 1 and vim.trim(results()[1]) == "src/target.lua" and counts() == "1 match"')
    assert(vim.deep_equal({ job }, run("return hay_jobs()")))
    input("<Esc>")
    expect("closed()")
    input(" fgrdcfg<C-q>")
    expect('vim.bo.buftype == "quickfix" and #vim.fn.getqflist() == 1')
    assert(run([[
        local hit = vim.fn.getqflist()[1]
        return hit.lnum == 2 and hit.col == 3 and hit.text == "  readConfig(value)"
    ]]))
    run("vim.cmd.cclose()")
    expect("closed()")
    input(" fw")
    expect('vim.api.nvim_get_current_line() == "readConfig" and (results()[1] or ""):find("target.lua:2:3", 1, true)')
    input("(value)")
    expect('vim.api.nvim_get_current_line() == "readConfig(value)"')
    input("<Esc>")
    expect("closed()")
    input(" fW")
    expect('vim.api.nvim_get_current_line() == "readConfig(value)" and (results()[1] or ""):find("target.lua:2:3", 1, true)')
    assert(run("return hay_job()") == job)
    input("<CR>")
    expect('closed() and vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 2, 2 })')
    run('vim.api.nvim_set_current_line("renamedSymbol()") vim.cmd.write()')
    input(" fgrdcfg")
    expect('vim.trim(results()[1] or "") == "No matches"')
    assert(run("return hay_job()") == job)
    input("<C-u>rnmsym")
    expect('#results() == 1 and results()[1]:find(":2:1  renamedSymbol()", 1, true) ~= nil')
    assert(run([[
        local marks = vim.api.nvim_buf_get_extmarks(result_buf, vim.api.nvim_get_namespaces().hay, 0, -1, { details = true })
        for _, mark in ipairs(marks) do
            if mark[4].hl_group == "Search" then return true end
        end
    ]]))
    input("<Esc>")
    expect('vim.fn.mode() == "n" and #vim.api.nvim_list_wins() == 2')
    write("new-target", "extraSymbol()")
    input(" fgexsym<Tab><C-u>rnmsym<Tab><C-q>")
    expect('vim.bo.buftype == "quickfix" and #vim.fn.getqflist() == 2')
    assert(run([[
        local list = vim.fn.getqflist()
        return list[1].text == "extraSymbol()" and list[2].lnum == 2 and list[2].text == "renamedSymbol()"
    ]]))
    run("vim.cmd.cclose()")
    expect('closed() and vim.api.nvim_get_current_line() == "renamedSymbol()"')
    input(" fgrnmsym<Tab><C-u>exsym<Tab><CR>")
    expect('closed() and #vim.fn.getqflist() == 2 and vim.fn.getqflist()[1].text == "renamedSymbol()"')
    assert(run([[
        local list = vim.fn.getqflist()
        return list[1].lnum == 2 and list[1].col == 1 and list[2].text == "extraSymbol()"
    ]]))
    input(" fgignored")
    expect('vim.trim(results()[1] or "") == "No matches"')
    run([[
        vim.api.nvim_set_current_line("sym")
        vim.fn.maparg("<Down>", "i", false, true).callback()
        vim.fn.maparg("<Tab>", "i", false, true).callback()
    ]])
    expect('#results() == 2 and results()[2]:sub(1, 2) == "+ "')
    input("<S-Tab>")
    expect('#results() == 2 and results()[2]:sub(1, 2) == "  "')
    input("<C-u>exsym")
    expect('results()[1]:find("extraSymbol()", 1, true) ~= nil')
    input("<C-u>rnmsym")
    expect('results()[1]:find("renamedSymbol()", 1, true) ~= nil')
    input("<C-u>exsym")
    expect('results()[1]:find("extraSymbol()", 1, true) ~= nil')
    write("new-target", "updated")
    run('vim.api.nvim_exec_autocmds("BufWritePost", { buffer = 0 })')
    expect('vim.trim(results()[1] or "") == "No matches"')
    input("<C-u>special<CR>")
    expect('vim.fn.mode() == "n" and vim.api.nvim_get_current_line() == "special"')
    write("src/long", ("猫"):rep(2500) .. "needle" .. ("é"):rep(2500))
    run('require("hay").grep({ cwd = ..., memory = 0, limit = 1 })', root .. "/src")
    input("needle")
    expect('#results() == 1 and results()[1]:find("long:1:7501", 1, true) and counts() == "' .. (count and "1 match" or "1+ matches") .. '"')
    expect("#hay_jobs() == 1 and hay_job() ~= " .. job)
    input("<CR>")
    expect('vim.fn.mode() == "n" and vim.api.nvim_win_get_cursor(0)[2] == 7500')
    run('require("hay").stop()')
    expect("closed() and not hay_job()")
    write("src/a-b-c.txt", "abc")
    write("src/ABC.txt", "ABC")
    run('require("hay").find_files({ path = "src", literal = true, query = "abc" })')
    expect('vim.trim(results()[1] or "") == "No matches"')
    local exact = assert(run("return hay_job()"))
    input("<Esc>")
    expect("closed()")
    run('require("hay").find_files({ path = "src", literal = true, ignore_case = true, query = "abc" })')
    expect('#results() == 1 and vim.trim(results()[1]) == "ABC.txt"')
    assert(vim.deep_equal({ exact }, run("return hay_jobs()")))
    input("<CR>")
    expect('closed() and vim.api.nvim_get_current_line() == "ABC"')
    run('require("hay").find_files({ path = "src", ignore_case = true, query = "ABC" })')
    expect('mode_flag() == "-z" and #results() == 2 and vim.trim(results()[2]) == "a-b-c.txt"')
    input("<Tab><M-Tab>")
    expect('mode_flag() == "-l" and counts():find("1 marked", 1, true) and #results() == 1 and results()[1] == "+ ABC.txt"')
    input("<M-Tab>")
    expect('mode_flag() == "-e" and counts():find("1 marked", 1, true) and vim.api.nvim_get_current_line() == "ABC"')
    input("<C-u>^A-")
    expect('vim.trim(results()[1]) == "a-b-c.txt"')
    input("<M-Tab>")
    expect('mode_flag() == "-z" and counts():find("1 marked", 1, true) and vim.trim(results()[1]) == "No matches"')
    input("<C-u>ABC")
    expect('#results() == 2 and results()[1] == "+ ABC.txt"')
    run('require("hay").find_files({ path = "src", regex = true, query = "^ABC[.]txt$" })')
    expect('vim.fn.mode() == "i" and mode_flag() == "-e" and #results() == 1 and results()[1] == "  ABC.txt"')
    input("<C-u>^a-b<Tab><M-Tab><C-u>ABC")
    expect('mode_flag() == "-z" and counts():find("1 marked", 1, true) and results()[1] == "  ABC.txt"')
    input("<C-u>abc")
    expect('#results() == 2 and results()[2] == "+ a-b-c.txt"')
    input("<M-Tab><Esc>")
    expect("closed()")
    run('require("hay").find_files({ path = "src", query = "abc" })')
    expect('mode_flag() == "-l" and vim.trim(results()[1]) == "No matches"')
    run('require("hay").find_files({ path = "src", fuzzy = true, query = "abc" })')
    expect('mode_flag() == "-z" and #results() == 2')
    run('require("hay").find_files({ path = "src", regex = true, query = "^a-" })')
    expect('mode_flag() == "-e" and vim.trim(results()[1]) == "a-b-c.txt"')
    run('require("hay").grep({ path = "src", query = "abc" })')
    expect('mode_flag() == "-z" and #results() == 2')
    assert(vim.deep_equal({ exact }, run("return hay_jobs()")))
    run([[
        local notify, failure = vim.notify
        vim.notify = function(msg) failure = msg end
        for _, options in ipairs({
            { literal = true, regex = true },
            { fuzzy = true, regex = true },
            { fuzzy = true, literal = true },
        }) do
            failure = nil
            require("hay").grep(options)
            assert(failure:find("only one matching mode", 1, true))
        end
        vim.notify = notify
    ]])
    expect("closed()")
    run('require("hay").stop()')
    expect("closed() and not hay_job()")

    assert(vim.wait(1100, function() return vim.uv.hrtime() >= log_settled_at end))
    run([[
        require("hay").grep({
            path = "large", memory = 1, max_file_size = 2 * 1024 * 1024,
            literal = true, query = "before",
        })
    ]])
    expect('vim.trim(results()[1] or "") == "log:1:1  before"')
    local log_job = assert(run("return hay_job()"))
    input("<C-u>edit")
    expect('vim.trim(results()[1] or "") == "No matches"')
    write_log("edited")
    input("ed")
    expect('vim.trim(results()[1] or "") == "log:1:1  edited"')
    input("<M-Tab><C-u>^before$")
    expect('mode_flag() == "-e" and vim.trim(results()[1] or "") == "No matches"')
    input("<C-u>^edit.d$")
    expect('vim.trim(results()[1] or "") == "log:1:1  edited"')
    assert(vim.deep_equal({ log_job }, run("return hay_jobs()")))
    run('require("hay").stop()')
    expect("closed() and not hay_job()")

    if total then
        input(" ff<C-u>many")
        expect('#results() == 128 and counts() == "150 matches"')
        input(("<Down>"):rep(127))
        expect("selected() == 128 and #results() == 128")
        input("<Down>")
        expect("selected() == 129 and #results() == 150")
        local names = run("return results()")
        local seen = {}
        for _, path in ipairs(names) do
            assert(path:find("many", 1, true) and not seen[path])
            seen[path] = true
        end
        input(("<Down>"):rep(30))
        expect("selected() == 150 and #results() == 150")
        input("<Esc>")
        expect("closed()")
        input(" ffmany" .. ("<Down>"):rep(140) .. "<CR>")
        expect('closed() and vim.api.nvim_buf_get_name(0) == "' .. root .. "/" .. vim.trim(names[141]) .. '"')
        input(" ffm<BS>" .. ("<Down>"):rep(128))
        expect('selected() == 129 and counts() == #results() .. " matches"')
        input("<Esc>")
        expect("closed()")
        assert(run('require("hay").find_files() return #results()') == 128)
        input("<Esc>")
        expect("closed()")

        local lines = {}
        for i = 1, 300 do lines[i] = "page line " .. i end
        assert(vim.fn.writefile(lines, root .. "/pages") == 0)
        local function open(options)
            run([[
                require("hay").grep(vim.tbl_extend("force", { path = "pages", literal = true, query = "page line" }, ...))
            ]], options or vim.empty_dict())
        end
        open()
        expect('#results() == 128 and counts() == "300 matches"')
        input(("<Down>"):rep(299))
        expect('selected() == 300 and #results() == 300 and results()[300]:find(":300:1  page line 300", 1, true)')
        input("<Down><Up>")
        expect("selected() == 299 and #results() == 300")
        input(" 30")
        expect("#results() == 2 and selected() == 1")
        input("<BS><BS><BS>")
        expect("#results() == 300 and selected() == 1")
        input("<Esc>")
        expect("closed()")

        open()
        expect("#results() == 128")
        input(("<Tab>"):rep(130))
        expect('selected() == 131 and counts() == "300 matches, 130 marked"')
        input("<C-q>")
        expect('vim.bo.buftype == "quickfix" and #vim.fn.getqflist() == 130')
        assert(run([[
            for i, hit in ipairs(vim.fn.getqflist()) do
                if hit.lnum ~= i then return false end
            end
            return true
        ]]))
        run("vim.cmd.cclose()")
        expect("closed()")

        open()
        expect("#results() == 128")
        input(("<Down>"):rep(127))
        expect("selected() == 128")
        run('press("<Down>") vim.api.nvim_set_current_line("page line 2")')
        expect('#results() == 111 and selected() == 1 and counts() == "111 matches"')
        input("<End><BS><BS>")
        expect("#results() == 128 and selected() == 1")
        input(("<Down>"):rep(128))
        expect("selected() == 129 and #results() == 256")
        input("<Esc>")
        expect("closed()")

        open({ memory = 0 })
        expect('mode_flag() == "-l" and #results() == 128 and counts() == "' .. (uncached.total and "300" or "128+") .. ' matches"')
        if uncached.total then
            input(("<Down>"):rep(299))
            expect('selected() == 300 and #results() == 300 and results()[300]:find(":300:1  page line 300", 1, true)')
        end
        input("<Esc>")
        expect("closed()")
        open({ memory = 0, literal = false, fuzzy = true })
        expect('mode_flag() == "-z" and #results() == 128 and counts() == "' .. (count and "300" or "128+") .. ' matches"')
        input(("<Down>"):rep(130) .. "<Tab>")
        if uncached.total then
            expect('selected() == 132 and #results() == 256 and counts() == "300 matches, 1 marked"')
        else
            expect('selected() == 128 and #results() == 128 and counts() == "' .. (count and "300" or "128+") .. ' matches, 1 marked"')
        end
        input("<Esc>")
        expect("closed()")

        open({ limit = 10 })
        expect('#results() == 10 and counts() == "300 matches"')
        input(("<Down>"):rep(9))
        expect("selected() == 10")
        run('press("<Down>") press("<CR>")')
        expect('closed() and vim.api.nvim_get_current_line() == "page line 11"')

        open()
        expect("#results() == 128")
        input(("<Down>"):rep(127))
        expect("selected() == 128")
        local crashed = run([[
            local job = hay_job()
            local pid = vim.fn.jobpid(job)
            vim.uv.kill(pid, "sigstop")
            press("<Down>")
            vim.uv.kill(pid, "sigkill")
            return job
        ]])
        expect("#hay_jobs() == 1 and hay_job() ~= " .. crashed .. " and #results() == 128 and selected() == 1")
        input(("<Down>"):rep(128))
        expect("selected() == 129 and #results() == 256")
        run('require("hay").stop()')
        expect("closed() and not hay_job()")
    end

    local name = "src/-my #100% | quit.lua"
    local path = root .. "/" .. name
    assert(vim.fn.writefile({ "header", "é Needle value", "Needle  value", "needle value" }, path) == 0)
    write("src/sibling.lua", "Needle value")
    write("outside.lua", "Needle value")
    run('require("hay").grep({ path = "src", literal = true, query = "Needle value" })')
    expect('#results() == 2 and results()[1]:find("Needle value", 1, true) ~= nil')
    local project = assert(run("return hay_job()"))
    input("<Esc>")
    expect("closed()")
    run('require("hay").grep({ path = ..., literal = true, query = "Needle value" })', name)
    expect('mode_flag() == "-l" and #results() == 1 and results()[1]:find(":2:4  é Needle value", 1, true) ~= nil')
    expect("#hay_jobs() == 1")
    local jobs = run("return hay_jobs()")
    assert(jobs[1] ~= project)
    check_target("./" .. vim.fs.basename(name))
    input("<M-Tab><C-u>Needle.value")
    expect('mode_flag() == "-e" and #results() == 1 and results()[1]:find(":2:4", 1, true)')
    input("<M-Tab>")
    expect('mode_flag() == "-z" and vim.trim(results()[1]) == "No matches"')
    input("<M-Tab><M-Tab>")
    expect('mode_flag() == "-e" and results()[1]:find(":2:4", 1, true)')
    input("<C-u>[")
    expect('results()[1]:find("unclosed regex", 1, true) ~= nil')
    input("<C-u>(?i:needle) {2}value")
    expect('#results() == 1 and results()[1]:find(":3:1  Needle  value", 1, true)')
    input("<C-u>Needle +value")
    expect('#results() == 2 and results()[2]:find(":3:1", 1, true)')
    input("<Down><Tab><M-Tab>")
    expect('mode_flag() == "-z" and counts():find("1 marked", 1, true) and vim.trim(results()[1]) == "No matches"')
    input("<M-Tab><M-Tab>")
    expect('mode_flag() == "-e" and counts():find("1 marked", 1, true) and #results() == 2 and results()[2]:sub(1, 2) == "+ "')
    run('require("hay").grep({ path = ..., regex = true, ignore_case = true, query = "^" })', name)
    expect('vim.fn.mode() == "i" and mode_flag() == "-e" and #results() == 4 and results()[1]:find(":1:1", 1, true)')
    input("<C-u>NEEDLE +VALUE")
    expect('#results() == 3 and results()[1]:find(":2:4", 1, true)')
    assert(vim.deep_equal(jobs, run("return hay_jobs()")))
    input("<CR>")
    expect("closed() and vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 2, 3 })")
    assert(run("return vim.api.nvim_buf_get_name(0)") == path)
    run('require("hay").grep({ path = vim.api.nvim_buf_get_name(0), literal = true, query = "Needle value" })')
    expect('#results() == 1 and results()[1]:find(":2:4  é Needle value", 1, true) ~= nil')
    assert(vim.deep_equal(jobs, run("return hay_jobs()")))
    input("<Esc>")
    expect("closed()")
    run('require("hay").grep({ path = ..., literal = true, ignore_case = true, query = "NEEDLE VALUE" })', path)
    expect('#results() == 2 and results()[1]:find(":2:4", 1, true) and results()[2]:find(":4:1", 1, true)')
    assert(vim.deep_equal(jobs, run("return hay_jobs()")))
    input("<Tab><Tab><C-q>")
    expect('vim.bo.buftype == "quickfix" and #vim.fn.getqflist() == 2')
    assert(run([[
        local hits = vim.fn.getqflist()
        return hits[1].lnum == 2 and hits[1].col == 4 and hits[2].lnum == 4 and hits[2].col == 1
            and hits[1].bufnr == hits[2].bufnr and vim.api.nvim_buf_get_name(hits[1].bufnr) == ...
    ]], path))
    run("vim.cmd.cclose()")
    expect("closed()")
    run('require("hay").grep({ path = ..., literal = true, ignore_case = true, query = "Needle", limit = 1 })', path)
    expect('#results() == 1 and results()[1]:find(":2:4", 1, true) ~= nil')
    assert(vim.deep_equal(jobs, run("return hay_jobs()")))
    input("<Esc>")
    expect("closed()")
    run('require("hay").grep({ path = "src", literal = true, query = "Needle value" })')
    expect('#results() == 2 and #hay_jobs() == 1 and hay_job() ~= ' .. jobs[1])
    run('require("hay").stop()')
    expect("closed() and not hay_job()")
    run('require("hay").find_files({ path = "src", query = "abc" })')
    expect('mode_flag() == "-l" and vim.trim(results()[1]) == "No matches"')
    run('require("hay").grep({ path = "src", query = "Ndlv", literal = false, regex = false })')
    expect('mode_flag() == "-z" and #results() == 3 and results()[1]:find("Needle", 1, true)')
    run('require("hay").grep({ path = "src", query = "Ndlv", fuzzy = false })')
    expect('mode_flag() == "-l" and vim.trim(results()[1]) == "No matches"')
    run('require("hay").grep({ path = "src", query = "^Needle +value$" })')
    expect('mode_flag() == "-e" and #results() == 2')
    input("<M-Tab>")
    expect('mode_flag() == "-z" and vim.trim(results()[1]) == "No matches"')
    input("<Esc>")
    expect("closed()")
    run('require("hay").grep({ cwd = ..., path = "sibling.lua", query = "NDLV", ignore_case = true })', root .. "/src")
    expect('#results() == 1 and results()[1]:find("sibling.lua:1:1", 1, true) ~= nil')
    local stopped = run("local job = hay_job() vim.fn.jobstop(job) return job")
    expect("#hay_jobs() == 1 and hay_job() ~= " .. stopped)
    input("<C-u>VALUE")
    expect('#results() == 1 and results()[1]:find("sibling.lua:1:8", 1, true) ~= nil')
    write("src/sibling.lua", "new content")
    run('vim.api.nvim_exec_autocmds("BufWritePost", { buffer = 0 })')
    expect('vim.trim(results()[1] or "") == "No matches"')
    input("<C-u>nwcnt")
    expect('#results() == 1 and results()[1]:find("new content", 1, true) ~= nil')
    run('vim.api.nvim_exec_autocmds("VimLeavePre", {})')
    expect("closed() and not hay_job()")
    run([[
        local notify = vim.notify
        vim.notify = function(msg) failure = msg end
        require("hay").grep({ path = "" })
        assert(failure:find("file or directory", 1, true))
        require("hay").grep({ path = "not-a-path" })
        assert(failure:find("not-a-path", 1, true))
        require("hay").find_files({ path = "src/sibling.lua" })
        assert(failure:find("directory", 1, true))
        vim.notify = notify
        failure = nil
    ]])
    expect("closed() and not hay_job()")
    local old = root .. "/old"
    vim.fn.mkdir(old)
    vim.fn.writefile({ "#!/bin/sh", [[echo "hay: unknown option '--glob'. Try --help." >&2]], "exit 2" }, old .. "/hay")
    assert(vim.fn.setfperm(old .. "/hay", "rwxr-xr-x") == 1)
    run([[
        vim.env.PATH = ... .. ":" .. vim.env.PATH
        vim.notify = function(msg) failure = msg end
    ]], old)
    input(" ff")
    expect('closed() and failure and failure:find("Update Hay to 0.16.0", 1, true) ~= nil')
    run('failure, vim.env.PATH = nil, "/nonexistent"')
    input(" ff")
    expect('closed() and failure and failure:find("hay", 1, true) ~= nil')
    run("failure = nil")
    input(" fg")
    expect('closed() and failure and failure:find("grep", 1, true) ~= nil')
    assert(run("return vim.v.errmsg") == "")

    local function restart(state_home)
        vim.fn.jobstop(editor)
        editor = launch(state_home)
        run([[
            local plugin, root = ...
            vim.opt.runtimepath:prepend(plugin)
            vim.cmd.cd(vim.fn.fnameescape(root))
            function flag(kind, options)
                require("hay")[kind](options)
                return vim.api.nvim_win_get_config(0).title[1][1]:match("%-%a")
            end
        ]], vim.fn.getcwd(), root)
    end
    restart(state)
    assert(run('return flag("grep", { regex = true })') == "-e")
    assert(run('return flag("grep")') == "-z")
    assert(run('return flag("find_files")') == "-l")
    local saved = run('return vim.fn.stdpath("state")') .. "/hay/grep"
    vim.fn.writefile({ "unknown" }, saved)
    restart(state)
    assert(run('return flag("grep")') == "-l")
    restart(root .. "/pick")
    assert(run('return flag("grep")') == "-l")
    assert(run([[
        vim.fn.maparg("<M-Tab>", "i", false, true).callback()
        return flag("grep")
    ]]) == "-e")
end

local ok, err = xpcall(test, debug.traceback)
vim.fn.jobstop(editor)
vim.fn.delete(root, "rf")
vim.fn.delete(state, "rf")
assert(ok, err)
print("hay.nvim tests passed" .. (total and "" or ". Skipped paging because this Hay does not report totals."))
