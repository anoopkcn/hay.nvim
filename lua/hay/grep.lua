local api = vim.api
local M = {}
local refresh_active

local function key(item)
    return item.path .. ":" .. item.line
end

local function format(item, width)
    local path = item.path
    local max_path = math.max(8, math.floor(width / 3))
    if #path > max_path then
        path = "…" .. vim.fn.strcharpart(path, math.max(0, vim.fn.strchars(path) - max_path + 1))
    end
    local prefix = ("%s:%d:%d  "):format(path, item.line, item.column)
    local offset = item.offset or 0
    local skip = math.max(0, item.column - offset - math.max(6, math.floor((width - #prefix) / 3)))
    while skip > 0 and item.text:byte(skip + 1) and item.text:byte(skip + 1) >= 128 and item.text:byte(skip + 1) < 192 do
        skip = skip - 1
    end
    return prefix .. item.text:sub(skip + 1), { prefix = #prefix, skip = offset + skip, matches = item.matches }
end

function M.open(options)
    local picker, page, session
    local marks, marked = {}, {}
    local queue, recent = {}, {}

    local function close(keep_insert)
        if not picker then return end
        refresh_active = nil
        session.detach()
        picker.close(keep_insert)
        picker, session = nil, nil
    end

    local function render()
        local width = math.floor(vim.o.columns / 2)
        if page.width ~= width then
            page.rows, page.spans = {}, {}
            for i, item in ipairs(page.items or {}) do
                page.rows[i], page.spans[i] = format(item, width)
            end
            page.width = width
        end
        local selected = {}
        for i, item in ipairs(page.items or {}) do
            selected[i] = marked[key(item)]
        end
        local message = page.error or (page.text == "" and "Type to grep") or (not page.done and "Searching…")
        picker.render(page.rows, selected, page.spans, message, page.done and (page.total or page.count))
        picker.select(page.row)
    end

    local function change(refresh)
        if not picker then return end
        local text, mode = picker.query()
        if page and text == page.text and mode == page.mode then return end
        if #queue == 0 and not refresh then
            for _, cached in ipairs(recent) do
                if cached.text == text and cached.mode == mode then
                    page = cached
                    page.row, page.moves, page.done, page.action = 1, {}, true, nil
                    render()
                    return
                end
            end
        end
        if page and queue[#queue] == page and not page.keep then table.remove(queue) end
        page = { text = text, mode = mode, row = 1, moves = {} }
        queue[#queue + 1] = page
        if #queue == 1 then session.search(page, refresh) end
        if text == "" then render() end
    end

    local function move(target, delta, mark)
        local item = target.items[target.row]
        if not item then return end
        if mark then
            local name = key(item)
            if marked[name] then
                for i, m in ipairs(marks) do
                    if key(m) == name then table.remove(marks, i) break end
                end
                marked[name] = nil
            else
                table.insert(marks, item)
                marked[name] = true
            end
            picker.count(#marks)
        end
        target.row = math.max(1, math.min(target.row + delta, #target.items))
    end

    local function accept(action)
        local item = marks[1] or page.items[page.row]
        if not item then return end
        local cwd = session.cwd
        close()
        if #marks > 0 or action == "quickfix" then
            local entries = {}
            for _, hit in ipairs(#marks > 0 and marks or { item }) do
                table.insert(entries, {
                    filename = vim.fs.joinpath(cwd, hit.path), lnum = hit.line, col = hit.column, text = hit.text,
                })
            end
            vim.fn.setqflist({}, " ", { title = "Hay grep", items = entries })
            if action == "quickfix" then
                vim.cmd.copen()
                return
            end
        end
        local origin = api.nvim_get_current_win()
        local function jump()
            if not api.nvim_win_is_valid(origin) then return end
            local ok, err = pcall(api.nvim_win_call, origin, function()
                vim.cmd.edit({
                    args = { vim.fs.joinpath(cwd, item.path) },
                    magic = { file = false, bar = false },
                })
                api.nvim_win_set_cursor(origin, { item.line, item.column - 1 })
                vim.cmd.normal({ args = { "zvzz" }, bang = true })
            end)
            if not ok then vim.notify("hay.nvim: " .. err, vim.log.levels.ERROR) end
        end
        if vim.fn.mode() == "i" then
            api.nvim_create_autocmd("ModeChanged", { pattern = "*:n", once = true, callback = vim.schedule_wrap(jump) })
        else
            jump()
        end
    end

    local function refresh()
        recent = {}
        if queue[1] and not queue[1].offset then
            session.search(queue[1], true)
        else
            queue, page = {}, nil
            change(true)
        end
    end

    local function receive(items, done, message, total, count)
        if not picker or not picker.active() then return end
        local target = queue[1]
        change()
        if not target or target ~= queue[1] then return end
        target.width = nil
        if target.offset then items = vim.list_extend(target.items, items) end
        target.items, target.done, target.error = items, done, message
        target.total, target.count = total, count
        if not done then
            if target == page then render() end
            return
        end
        if not target.offset and not target.error and target.text ~= "" then
            if #recent == 8 then table.remove(recent, 1) end
            recent[#recent + 1] = target
        end
        for i, action in ipairs(target.moves) do
            if session.more(target, action.delta, queue) then
                target.moves = vim.list_slice(target.moves, i)
                return
            end
            move(target, action.delta, action.mark)
        end
        target.moves = {}
        table.remove(queue, 1)
        if queue[1] then
            session.search(queue[1])
            return
        end
        render()
        if page.action then accept(page.action) end
    end

    local function fail(message)
        close()
        vim.notify("hay.nvim: " .. message, vim.log.levels.ERROR)
    end

    local err
    session, err = require("hay.session").start("grep", options, {
        results = receive,
        error = fail,
        close = close,
        restart = refresh,
        limit = options.limit or 128,
    })
    if not session then return fail(err) end
    refresh_active = refresh
    picker = require("hay.picker").open({
        change = change,
        cancel = close,
        move = function(delta, mark)
            change()
            if page.done then session.more(page, delta, queue) end
            if not page.done then
                table.insert(page.moves, { delta = delta, mark = mark })
                if mark then page.keep = true end
                return
            end
            local row = page.row
            move(page, delta, mark)
            if mark and page.items[row] then picker.mark(row, marked[key(page.items[row])]) end
            picker.select(page.row)
        end,
        accept = function(action)
            change()
            if page.done then accept(action) else page.action = action end
        end,
    }, "grep", options)
    change()
    return close
end

api.nvim_create_autocmd("BufWritePost", {
    group = api.nvim_create_augroup("HayGrep", {}),
    callback = function()
        if refresh_active then refresh_active() end
    end,
})

return M
