local M = {}
local cancel

local function open(start, options)
    local replacing = cancel ~= nil
    if replacing then cancel(true) end
    cancel = start(options or {})
    if replacing and not cancel then vim.cmd.stopinsert() end
end

function M.grep(options)
    open(require("hay.grep").open, options)
end

function M.stop()
    require("hay.session").stop()
end

local function files(options)
    local picker, session, current
    local pending = {}
    local marks, marked = {}, {}

    local function close(keep_insert)
        if not picker then return end
        picker.close(keep_insert)
        session.detach()
        picker, cancel = nil, nil
    end

    local function fail(message)
        close()
        vim.notify("hay.nvim: " .. message, vim.log.levels.ERROR)
    end

    local function preview(page, paths, total)
        if page ~= current or page.paths or #page.moves > 0 then return end
        if #paths > 0 then page.paths = paths end
        picker.render(paths, marked, nil, "Refreshing…", total)
        picker.select(1)
    end

    local function change()
        local text, mode = picker.query()
        if current and text == current.text and mode == current.mode then return end
        if current and pending[#pending] == current and not current.has_toggle then table.remove(pending) end
        current = { text = text, mode = mode, row = 1, moves = {} }
        pending[#pending + 1] = current
        if #pending == 1 then
            local cached, total = session.search(current)
            if cached then preview(current, cached, total) end
        end
    end

    local function toggle(path)
        if marked[path] then
            marked[path] = nil
            table.remove(marks, vim.fn.index(marks, path) + 1)
        else
            marked[path] = true
            marks[#marks + 1] = path
        end
        picker.count(#marks)
    end

    local function move(page, delta, mark)
        local path = page.paths[page.row]
        if not path then return end
        if mark then
            toggle(path)
            if not page.done then
                page.toggled = page.toggled or {}
                page.toggled[path] = true
            end
        end
        page.row = math.max(1, math.min(page.row + delta, #page.paths))
    end

    local function open_selected(action)
        local files = #marks > 0 and marks or { current.paths[current.row] }
        if #files == 0 then return end
        close()
        if action == "quickfix" then
            local entries = {}
            for i, path in ipairs(files) do
                entries[i] = { filename = vim.fs.joinpath(session.cwd, path) }
            end
            vim.fn.setqflist({}, " ", { title = "Hay files", items = entries })
            vim.cmd.copen()
            return
        end
        for i, path in ipairs(files) do
            local ok, err = pcall(i == 1 and vim.cmd.edit or vim.cmd.badd, {
                args = { vim.fs.joinpath(session.cwd, path) },
                magic = { file = false, bar = false },
            })
            if not ok then return fail(err) end
        end
    end

    local function receive(paths, done, message, total)
        if not picker or not picker.active() then return end
        local page = pending[1]
        change()
        if not page or page ~= pending[1] then return end
        if not done then return preview(page, paths, total) end
        if page.offset then
            paths = vim.list_extend(page.paths, paths)
        elseif page.paths and (page.moved or page.action) then
            local row = vim.fn.index(paths, page.paths[page.row]) + 1
            page.row = math.max(1, row)
            for path in pairs(page.toggled or {}) do
                if marked[path] and vim.fn.index(paths, path) < 0 then
                    toggle(path)
                    page.action = nil
                end
            end
            if row == 0 and #marks == 0 then page.action = nil end
        end
        page.paths, page.done, page.total = paths, true, total
        for i, key in ipairs(page.moves) do
            if session.more(page, key.delta, pending) then
                page.moves = vim.list_slice(page.moves, i)
                return
            end
            move(page, key.delta, key.mark)
        end
        page.moves = {}
        table.remove(pending, 1)
        if pending[1] then
            session.search(pending[1])
            return
        end
        picker.render(paths, marked, nil, message, total)
        picker.select(page.row)
        if page.action then open_selected(page.action) end
    end

    local err
    session, err = require("hay.session").start("files", options, {
        results = receive,
        error = fail,
        close = close,
        restart = function()
            if pending[1] and not pending[1].offset then
                session.search(pending[1])
            else
                pending, current = {}, nil
                change()
            end
        end,
        limit = 128,
    })
    if not session then return fail(err) end
    picker = require("hay.picker").open({
        change = change,
        cancel = close,
        move = function(delta, mark)
            change()
            if mark then current.has_toggle = true end
            if current.done then session.more(current, delta, pending) end
            if not current.paths or (current.offset and not current.done) then
                current.moves[#current.moves + 1] = { delta = delta, mark = mark }
                return
            end
            current.moved = true
            local row = current.row
            move(current, delta, mark)
            if mark and current.paths[row] then
                picker.mark(row, marked[current.paths[row]])
            end
            picker.select(current.row)
        end,
        accept = function(action)
            change()
            if current.done then open_selected(action) else current.action = action end
        end,
    }, "files", options, session.buffers)
    change()
    return close
end

function M.find_files(options)
    open(files, options)
end

return M
