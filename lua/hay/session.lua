local api = vim.api
local M = {}
local worker

function M.stop()
    local w = worker
    if not w then return end
    worker = nil
    if w.client then w.client.close() end
    if w.job then vim.fn.jobstop(w.job) end
    if w.buffers then require("hay.picker").release(w.buffers) end
end

local function fail(w, message)
    if w.client then w.client.error(message) end
    M.stop()
end

local function send(w, text, refresh, offset)
    w.id = w.id + 1
    local request = w.request
    request.id, request.query, request.refresh, request.offset = w.id, text, refresh, offset
    local line = vim.json.encode(request)
    local ok, sent = pcall(vim.fn.chansend, w.job, line .. "\n")
    if not ok or sent == 0 then pcall(vim.fn.jobstop, w.job) end
end

local function launch(w)
    local tail, diagnostic = {}, ""
    local function receive(job, data)
        if worker ~= w or job ~= w.job then return end
        for i, part in ipairs(data) do
            if i == #data then
                if part ~= "" then tail[#tail + 1] = part end
                break
            end
            local line = part
            if #tail > 0 then
                tail[#tail + 1] = part
                line, tail = table.concat(tail), {}
            end
            local offset = w.request.offset or 0
            local first = w.request.mode == "files" and w.request.query == "" and offset == 0
            if line ~= "" and (w.client or first) then
                local ok, page = pcall(vim.json.decode, line)
                if not ok or type(page) ~= "table" or type(page.results) ~= "table" then
                    return fail(w, "Invalid response from Hay")
                end
                if page.id == w.id or page.id == 0 then
                    local total = page.total
                    if page.done and not total and #page.results < w.request.limit then total = offset + #page.results end
                    if first and not page.error then w.first, w.total = vim.list_slice(page.results), total end
                    if w.client then w.client.results(page.results, page.done, page.error, total, page.count) end
                end
            end
        end
    end

    local ok, job = pcall(vim.fn.jobstart, w.command, {
        cwd = w.cwd,
        on_stdout = receive,
        on_stderr = function(_, data)
            diagnostic = diagnostic .. table.concat(data, "\n")
        end,
        on_exit = function(id, code)
            if worker ~= w or id ~= w.job then return end
            w.job = nil
            if not w.client then return M.stop() end
            if diagnostic:find("unknown option '--glob'", 1, true) then
                return fail(w, "Update Hay to 0.16.0 or later. " .. w.exe .. " does not support --glob.")
            end
            if w.retried or code == 2 then
                return fail(w, diagnostic ~= "" and vim.trim(diagnostic) or ("Hay exited with status " .. code))
            end
            w.retried = true
            w.first = nil
            local err = launch(w)
            if err then return fail(w, err) end
            w.client.restart()
        end,
    })
    if not ok or job <= 0 then
        local name = w.request.mode == "files" and "file search" or "grep"
        return "Could not start hay " .. name .. ". Check your PATH and search directory."
    end
    w.job = job
end

local function target(kind, options)
    local cwd = vim.fn.fnamemodify(options.cwd or vim.fn.getcwd(), ":p")
    local path = options.path
    if path == nil then return cwd, "." end
    if type(path) ~= "string" or path == "" then return nil, "Specify a file or directory to search." end
    if path:sub(1, 1) ~= "/" and path ~= "~" and path:sub(1, 2) ~= "~/" then
        path = vim.fs.joinpath(cwd, path)
    end
    path = vim.fn.fnamemodify(path, ":p")
    local stat = vim.uv.fs_stat(path)
    if not stat then return nil, "Cannot access " .. path end
    if stat.type == "directory" then return path, "." end
    if kind == "files" then return nil, "find_files needs a directory. Use grep to search a file." end
    if stat.type ~= "file" then return nil, "Expected a file or directory." end
    local name = vim.fs.basename(path)
    if name:sub(1, 1) == "-" then name = "./" .. name end
    return vim.fs.dirname(path), name
end

function M.start(kind, options, client)
    if (options.literal and options.regex) or (options.fuzzy and (options.literal or options.regex)) then
        return nil, "Choose only one matching mode (literal, regex or fuzzy)."
    end
    local cwd, path = target(kind, options)
    if not cwd then return nil, path end
    local exe = vim.fn.exepath("hay")
    local command = { "hay", "--glob", path, "--session", "--json" }
    if options.hidden then table.insert(command, "--hidden") end
    if options.no_ignore then table.insert(command, "--no-ignore") end

    local request = {
        mode = kind,
        ignore_case = options.ignore_case,
        limit = client.limit,
    }
    if kind == "grep" then
        request.grep_memory = options.memory
        request.max_file_size = options.max_file_size
    end

    local w = worker
    local refresh = w and w.cwd == cwd and w.exe == exe and vim.deep_equal(w.command, command)
    if refresh then
        w.request = request
    else
        M.stop()
        w = { cwd = cwd, exe = exe, command = command, id = 0, request = request }
        local err = launch(w)
        if err then return nil, err end
        worker = w
    end
    if kind == "files" then w.buffers = w.buffers or {} end
    w.client, w.retried = client, false
    local function search(page, rescan)
        local cached = kind == "files" and refresh and page.text == "" and w.first or nil
        request.literal = page.mode == "literal" or nil
        request.regex = page.mode == "regex" or nil
        send(w, page.text, refresh or rescan, page.offset)
        refresh = false
        return cached, w.total
    end
    return {
        cwd = cwd,
        buffers = w.buffers,
        search = search,
        more = function(page, delta, queue)
            local loaded = #(page.items or page.paths)
            if delta < 0 or page.row < loaded or loaded >= (page.total or 0) then return false end
            page.done, page.offset = false, loaded
            queue[1] = page
            search(page, false)
            return true
        end,
        detach = function()
            if w.client ~= client then return end
            w.client = nil
            if kind == "grep" and worker == w and w.job and request.query ~= "" then send(w, "") end
        end,
    }
end

api.nvim_create_autocmd("VimLeavePre", {
    group = api.nvim_create_augroup("HaySessions", {}),
    callback = M.stop,
})

return M
