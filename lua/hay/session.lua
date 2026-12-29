local api = vim.api
local M = {}
local workers = {}

local function stop(w)
    if not w or workers[w.key] ~= w then return end
    workers[w.key] = nil
    if w.client then w.client.close() end
    if w.job then vim.fn.jobstop(w.job) end
    if w.buffers then require("hay.picker").release(w.buffers) end
end

function M.stop(kind)
    stop(workers[kind])
    if kind == "grep" then stop(workers.file_grep) end
end

local function fail(w, message)
    if w.client then w.client.error(message) end
    stop(w)
end

local function send(w, text, refresh, limit)
    w.id, w.text = w.id + 1, text
    local line = vim.json.encode({ id = w.id, query = text, refresh = refresh, limit = limit })
    local ok, sent = pcall(vim.fn.chansend, w.job, line .. "\n")
    if not ok or sent == 0 then pcall(vim.fn.jobstop, w.job) end
end

local function launch(w)
    local tail, diagnostic = {}, ""
    local function receive(job, data)
        if workers[w.key] ~= w or job ~= w.job then return end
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
            if line ~= "" and (w.client or w.buffers and w.text == "") then
                local ok, page = pcall(vim.json.decode, line)
                if not ok or type(page) ~= "table" or type(page.results) ~= "table" then
                    return fail(w, "Invalid response from Hay")
                end
                if page.id == w.id or page.id == 0 then
                    if w.buffers and w.text == "" and not page.error then w.first = page.results end
                    if w.client then w.client.results(page.results, page.done, page.error) end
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
            if workers[w.key] ~= w or id ~= w.job then return end
            w.job = nil
            if not w.client then return stop(w) end
            if w.retried or code == 2 then
                return fail(w, diagnostic ~= "" and vim.trim(diagnostic) or ("Hay exited with status " .. code))
            end
            w.retried, w.first = true, nil
            local err = launch(w)
            if err then return fail(w, err) end
            w.client.restart()
        end,
    })
    if not ok or job <= 0 then
        local name = w.buffers and "file search" or "grep"
        return "Could not start hay " .. name .. ". Check your PATH and search directory."
    end
    w.job = job
end

local function target(kind, options)
    local cwd = vim.fn.fnamemodify(options.cwd or vim.fn.getcwd(), ":p")
    local path = options.path
    if path == nil then return cwd, ".", kind end
    if type(path) ~= "string" or path == "" then return nil, "Specify a file or directory to search." end
    if path:sub(1, 1) ~= "/" and path ~= "~" and path:sub(1, 2) ~= "~/" then
        path = vim.fs.joinpath(cwd, path)
    end
    path = vim.fn.fnamemodify(path, ":p")
    local stat = vim.uv.fs_stat(path)
    if not stat then return nil, "Cannot access " .. path end
    if stat.type == "directory" then return path, ".", kind end
    if kind == "files" then return nil, "find_files needs a directory. Use grep to search a file." end
    if stat.type ~= "file" then return nil, "Expected a file or directory." end
    local name = vim.fs.basename(path)
    if name:sub(1, 1) == "-" then name = "./" .. name end
    return vim.fs.dirname(path), name, "file_grep"
end

function M.start(kind, options, client)
    local cwd, path, key = target(kind, options)
    if not cwd then return nil, path end
    local command = { "hay", path, "--session", "--json" }
    if kind == "grep" then
        table.insert(command, "--grep")
        if options.memory then table.insert(command, "--grep-memory=" .. options.memory) end
        if options.max_file_size then table.insert(command, "--max-file-size=" .. options.max_file_size) end
    end
    if options.hidden then table.insert(command, "--hidden") end
    if options.no_ignore then table.insert(command, "--no-ignore") end
    if options.literal then table.insert(command, "--literal") end
    if options.ignore_case then table.insert(command, "--ignore-case") end

    local exe = vim.fn.exepath("hay")
    local w = workers[key]
    local refresh = w and w.cwd == cwd and w.exe == exe and vim.deep_equal(w.command, command)
    if not refresh then
        stop(w)
        w = { key = key, cwd = cwd, exe = exe, command = command, id = 0 }
        if kind == "files" then w.buffers = {} end
        local err = launch(w)
        if err then return nil, err end
        workers[key] = w
    end
    w.client, w.retried = client, false
    return {
        cwd = cwd,
        buffers = w.buffers,
        search = function(text, rescan)
            local cached = refresh and text == "" and w.first or nil
            send(w, text, refresh or rescan, client.limit)
            refresh = false
            return cached
        end,
        detach = function()
            if w.client ~= client then return end
            w.client = nil
            if kind == "grep" and workers[key] == w and w.job and w.text ~= "" then send(w, "") end
        end,
    }
end

api.nvim_create_autocmd("VimLeavePre", {
    group = api.nvim_create_augroup("HaySessions", {}),
    callback = function()
        M.stop("files")
        M.stop("grep")
    end,
})

return M
