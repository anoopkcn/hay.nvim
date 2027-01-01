local api = vim.api
local ns = api.nvim_create_namespace("hay")
local M = {}
local next_mode = { fuzzy = "literal", literal = "regex", regex = "fuzzy" }
local default_mode = { files = "fuzzy", grep = "literal" }
local last_mode = {}
local flags = { fuzzy = "-z", literal = "-l", regex = "-e" }

local function mode_file(kind)
    return vim.fs.joinpath(vim.fn.stdpath("state"), "hay", kind)
end

local function recall(kind)
    local file = io.open(mode_file(kind))
    local mode = file and file:read()
    if file then file:close() end
    return flags[mode] and mode or default_mode[kind]
end

local function remember(kind, mode)
    last_mode[kind] = mode
    local path = mode_file(kind)
    pcall(vim.fn.mkdir, vim.fs.dirname(path), "p")
    local file = io.open(path, "w")
    if file then
        file:write(mode)
        file:close()
    end
end

local function layout()
    local width = math.max(1, math.floor(vim.o.columns / 2))
    local col = math.max(0, math.floor((vim.o.columns - width - 2) / 2))
    local height = math.min(15, math.max(1, math.floor(vim.o.lines * 0.4)))
    return { relative = "editor", row = 0, col = col, width = width, height = 1 },
        { relative = "editor", row = 2, col = col, width = width, height = height }
end

local function window(config, focus, border, buf, keep)
    if not buf or not api.nvim_buf_is_loaded(buf) then
        buf = api.nvim_create_buf(false, true)
        vim.bo[buf].bufhidden = keep and "hide" or "wipe"
    end
    config.style = "minimal"
    config.border = border
    config.focusable = focus
    local win = api.nvim_open_win(buf, focus, config)
    vim.wo[win][0].wrap = false
    vim.wo[win][0].scrolloff = 0
    return buf, win
end

local function bind(input, state)
    local function map(keys, action, ...)
        local args = { ... }
        local function callback()
            if state.actions then state.actions[action](unpack(args)) end
        end
        for _, key in ipairs(keys) do
            vim.keymap.set({ "i", "n" }, key, callback, { buffer = input, silent = true })
        end
    end
    map({ "<C-n>", "<Down>" }, "move", 1)
    map({ "<C-p>", "<Up>" }, "move", -1)
    map({ "<Tab>" }, "move", 1, true)
    map({ "<S-Tab>" }, "move", -1, true)
    map({ "<M-Tab>" }, "cycle")
    map({ "<CR>" }, "accept", "open")
    map({ "<C-q>" }, "accept", "quickfix")
    map({ "<Esc>", "<C-c>" }, "cancel")

    state.group = api.nvim_create_augroup("HayPicker" .. input, {})
    api.nvim_create_autocmd({ "TextChangedI", "TextChangedP", "TextChanged" }, {
        group = state.group, buffer = input,
        callback = function()
            if state.actions then state.actions.change() end
        end,
    })
    api.nvim_create_autocmd("BufLeave", {
        group = state.group, buffer = input,
        callback = function()
            if not state.actions then return end
            vim.cmd.stopinsert()
            vim.schedule(state.actions.cancel)
        end,
    })
    api.nvim_create_autocmd("WinClosed", {
        group = state.group,
        callback = function(event)
            local win = tonumber(event.match)
            if state.actions and (win == state.prompt or win == state.results) then
                vim.schedule(state.actions.cancel)
            end
        end,
    })
    api.nvim_create_autocmd("VimResized", {
        group = state.group,
        callback = function()
            if not state.actions then return end
            local top, bottom = layout()
            api.nvim_win_set_config(state.prompt, top)
            api.nvim_win_set_config(state.results, bottom)
        end,
    })
end

function M.release(buffers)
    if buffers.group then api.nvim_del_augroup_by_id(buffers.group) end
    for _, buf in ipairs({ buffers.input, buffers.list }) do
        if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
    end
end

function M.open(actions, kind, options, buffers)
    local input_config, list_config = layout()
    last_mode[kind] = last_mode[kind] or recall(kind)
    local mode = last_mode[kind]
    if options.regex then
        mode = "regex"
    elseif options.literal or options.fuzzy == false then
        mode = "literal"
    elseif options.fuzzy or options.literal == false or options.regex == false then
        mode = "fuzzy"
    end
    local state = buffers or {}
    local list, results = window(list_config, false, { "├", "─", "┤", "│", "╯", "─", "╰", "│" }, state.list, buffers)
    local input, prompt = window(input_config, true, { "╭", "─", "╮", "│", "", "", "", "│" }, state.input, buffers)
    if state.input ~= input then
        if state.group then api.nvim_del_augroup_by_id(state.group) end
        bind(input, state)
    end
    state.prompt, state.results = prompt, results
    state.input, state.list, state.actions = input, list, actions
    local query = options.query
    vim.bo[list].undolevels = -1
    vim.bo[input].textwidth = 0
    vim.wo[results][0].cursorlineopt = "line"
    vim.wo[results][0].winhighlight = "CursorLine:PmenuSel"
    if query and query ~= "" then
        api.nvim_buf_set_lines(input, 0, -1, false, { (query:gsub("[\r\n]+", " ")) })
    end
    api.nvim_buf_set_extmark(input, ns, 0, 0, {
        virt_text = { { "❯ ", "FloatTitle" } },
        virt_text_pos = "inline",
        right_gravity = false,
    })

    local matches, marks = nil, 0
    local function show_title()
        local parts = { flags[mode], matches }
        if marks > 0 then parts[#parts + 1] = marks .. " marked" end
        api.nvim_win_set_config(prompt, { title = " " .. table.concat(parts, ", ") .. " ", title_pos = "right" })
    end
    show_title()

    actions.cycle = function()
        mode = next_mode[mode]
        remember(kind, mode)
        show_title()
        actions.change()
    end
    vim.cmd.startinsert({ bang = true })

    return {
        active = function()
            return api.nvim_get_current_win() == prompt and api.nvim_get_current_buf() == input
                and api.nvim_win_is_valid(results)
        end,
        query = function()
            local lines = api.nvim_buf_get_lines(input, 0, -1, false)
            local text = table.concat(lines, " ")
            if #lines > 1 then
                api.nvim_buf_set_lines(input, 0, -1, false, { text })
                api.nvim_win_set_cursor(prompt, { 1, #text })
            end
            return text, mode
        end,
        count = function(n)
            marks = n
            show_title()
        end,
        mark = function(row, marked)
            api.nvim_buf_set_text(list, row - 1, 0, row - 1, 1, { marked and "+" or " " })
        end,
        render = function(paths, marked, spans, message, total)
            matches = nil
            if #paths > 0 then
                matches = (total or #paths) .. (not total and "+ matches" or total == 1 and " match" or " matches")
            end
            show_title()
            local lines = {}
            for i, path in ipairs(paths) do
                lines[i] = (marked[spans and i or path] and "+ " or "  ") .. path
            end
            if #lines == 0 then lines[1] = "  " .. (message or "No matches") end
            if spans then api.nvim_buf_clear_namespace(list, ns, 0, -1) end
            api.nvim_buf_set_lines(list, 0, -1, false, lines)
            for i, span in ipairs(spans or {}) do
                local offset = span.prefix + 2
                api.nvim_buf_set_extmark(list, ns, i - 1, 2, { end_col = offset, hl_group = "Comment" })
                local first, last
                local function highlight()
                    if first then
                        api.nvim_buf_set_extmark(list, ns, i - 1, first, { end_col = last + 1, hl_group = "Search" })
                    end
                end
                for _, byte in ipairs(span.matches) do
                    local col = offset + byte - span.skip
                    if col >= offset and col < #lines[i] then
                        if not last or col > last + 1 then
                            highlight()
                            first = col
                        end
                        last = col
                    end
                end
                highlight()
            end
            vim.wo[results][0].cursorline = #paths > 0
        end,
        select = function(row)
            api.nvim_win_set_cursor(results, { row, 0 })
        end,
        close = function(keep_insert)
            if not buffers then api.nvim_del_augroup_by_id(state.group) end
            state.actions = nil
            if not keep_insert and api.nvim_get_current_win() == prompt then vim.cmd.stopinsert() end
            if api.nvim_win_is_valid(results) then api.nvim_win_close(results, true) end
            if api.nvim_win_is_valid(prompt) then api.nvim_win_close(prompt, true) end
            if buffers then
                if api.nvim_buf_is_loaded(list) then api.nvim_buf_set_lines(list, 0, -1, false, {}) end
                if api.nvim_buf_is_loaded(input) then
                    local undo = vim.bo[input].undolevels
                    vim.bo[input].undolevels = -1
                    api.nvim_buf_set_lines(input, 0, -1, false, {})
                    vim.bo[input].undolevels = undo
                    api.nvim_buf_clear_namespace(input, ns, 0, -1)
                end
            end
        end,
    }
end

return M
