-- Warnings and errors (toggled by Ctrl+D)
--   a language server on the buffer (clangd, ts_ls, rust-analyzer...): its own diagnostics, nothing is added here
--   C / C++ without clangd: clang -fsyntax-only on the buffer (errors, warnings, #warning, #error, missing includes...)
--   others without a server: syntax errors found by treesitter
local project = require('matching.project')
local M = {}

local namespace = vim.api.nvim_create_namespace('checks')
local severity = vim.diagnostic.severity
local jobs = {}   -- buffer -> 'running' | 'again' (clang check in progress)
local timers = {} -- buffer -> debounce timer
local fast_timers = {}
local fast_namespace = vim.api.nvim_create_namespace('checks_fast')
local delay = 300

M.enabled = false

--------------------------------------------------------------------------------
-- Look
--------------------------------------------------------------------------------
local function set_highlights()
    -- Translucent backgrounds on the whole line: red = error, yellow = warning, violet = info, blue = hint
    local colors = {
        Error = { fg = '#eb6f92', bg = '#3a2230' }, Warn = { fg = '#f6c177', bg = '#3a3322' },
        Info = { fg = '#c4a7e7', bg = '#2c2640' }, Hint = { fg = '#9ccfd8', bg = '#223338' },
    }
    for name, color in pairs(colors) do
        vim.api.nvim_set_hl(0, 'DiagLine' .. name, { bg = color.bg })
        vim.api.nvim_set_hl(0, 'DiagnosticVirtualText' .. name, { fg = color.fg, bg = color.bg })
        vim.api.nvim_set_hl(0, 'DiagnosticUnderline' .. name, { undercurl = true, sp = color.fg })
    end
end

--------------------------------------------------------------------------------
-- C / C++
--------------------------------------------------------------------------------
local function word_end(buf, lnum, col)
    local text = vim.api.nvim_buf_get_lines(buf, lnum, lnum + 1, false)[1] or ''
    local finish = text:match('^[%w_]+()', col + 1)
    return finish and (finish - 1) or col + 1
end

-- Heavy includes (libutils, STL...) make clang slow (seconds): they are compiled once into a precompiled header kept in
-- the cache folder, then only the body of the file is checked (loading the header still costs ~0.5 s for libutils)
local cache_dir = vim.fn.stdpath('cache') .. '/checks'
local building = {} -- pch key -> true while being built
local failed = {}   -- pch key -> true when the includes do not compile (a missing include...): full check instead
local checked = {}  -- buffer -> changedtick of the last check started

local function clean_cache()
    local handle = vim.uv.fs_scandir(cache_dir)
    local limit = os.time() - 7 * 24 * 3600
    while handle do
        local name = vim.uv.fs_scandir_next(handle)
        if not name then break end
        local stat = vim.uv.fs_stat(cache_dir .. '/' .. name)
        if stat and stat.mtime.sec < limit then os.remove(cache_dir .. '/' .. name) end
    end
end

local function options_of(buf, cpp, includes)
    local name = vim.api.nvim_buf_get_name(buf)
    local dir = vim.fn.fnamemodify(name, ':p:h')
    local cwd = vim.fn.getcwd()
    local options = {
        '-fno-color-diagnostics', '-fno-caret-diagnostics', '-ferror-limit=30', '-Wall', '-Wextra',
        '-Wno-pragma-once-outside-header', '-I', dir, '-I', dir .. '/include', '-I', cwd, '-I', cwd .. '/include',
    }
    -- Compile database (CMake, bear...) or, without it, the include / src folders above the file and the headers found
    vim.list_extend(options, project.options(name, includes, cpp))
    return options
end

local function diagnostics_of(buf, stderr)
    local diagnostics = {}
    for line in (stderr or ''):gmatch('[^\n]+') do
        local lnum, col, kind, message = line:match('^<stdin>:(%d+):(%d+): ([%a ]+): (.*)$')
        if lnum and (kind == 'error' or kind == 'fatal error' or kind == 'warning') then
            local row = tonumber(lnum) - 1
            local column = tonumber(col) - 1
            table.insert(diagnostics, {
                lnum = row, col = column, end_col = word_end(buf, row, column), source = 'clang',
                severity = kind == 'warning' and severity.WARN or severity.ERROR, message = message,
            })
        end
    end
    return diagnostics
end

-- Lines of the buffer where only the #include lines (prefix) or everything else (body) are kept: same line numbers
local function split_includes(buf)
    local prefix, body, count, paths = {}, {}, 0, {}
    for index, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        if line:match('^%s*#%s*include') then
            prefix[index], body[index] = line, ''
            count = count + 1
            table.insert(paths, line:match('^%s*#%s*include%s*["<]([^">]+)[">]'))
        else
            prefix[index], body[index] = '', line
        end
    end
    return table.concat(prefix, '\n') .. '\n', table.concat(body, '\n') .. '\n', count, paths
end

-- Everything needed to check a buffer with clang, and its precompiled header
local function plan_of(buf, filetype)
    local name = vim.api.nvim_buf_get_name(buf)
    local header = name:match('%.hpp$') or name:match('%.hh$') or name:match('%.hxx$') or name:match('%.h$')
    local cpp = filetype == 'cpp'
    local plan = {
        buf = buf, cpp = cpp, compiler = cpp and 'clang++' or 'clang',
        language = (cpp and 'c++' or 'c') .. (header and '-header' or ''),
    }
    plan.prefix, plan.body, plan.includes, plan.paths = split_includes(buf)
    plan.options = options_of(buf, cpp, plan.paths)
    plan.key = vim.fn.sha256(plan.compiler .. plan.language .. table.concat(plan.options, ' ') .. plan.prefix)
    plan.pch = cache_dir .. '/' .. plan.key .. '.pch'
    return plan
end

local function build_pch(plan)
    if building[plan.key] or failed[plan.key] or vim.uv.fs_stat(plan.pch) then return end
    building[plan.key] = true
    vim.fn.mkdir(cache_dir, 'p')
    clean_cache()
    local command = vim.fn.executable('nice') == 1 and { 'nice', '-n', '10' } or {}
    vim.list_extend(command, { plan.compiler, '-x', (plan.cpp and 'c++' or 'c') .. '-header' })
    vim.list_extend(command, plan.options)
    vim.list_extend(command, { '-o', plan.pch, '-' })
    vim.system(command, { stdin = plan.prefix, text = true }, function(result)
        vim.schedule(function()
            building[plan.key] = nil
            if result.code ~= 0 then failed[plan.key] = true; os.remove(plan.pch) end
        end)
    end)
end

-- done(): the check is over (a new one starts when the buffer changed meanwhile)
local function run_clang(buf, filetype, done)
    local plan = plan_of(buf, filetype)

    local function apply(result)
        if vim.api.nvim_buf_is_valid(buf) and M.enabled then
            vim.diagnostic.set(namespace, buf, diagnostics_of(buf, result.stderr))
            vim.diagnostic.set(fast_namespace, buf, {}) -- clang is the reference, the quick syntax check steps aside
        end
        done()
    end

    local function command_of(extra)
        local command = { plan.compiler, '-fsyntax-only', '-x', plan.language }
        vim.list_extend(command, plan.options)
        vim.list_extend(command, extra or {})
        table.insert(command, '-')
        return command
    end

    local function full()
        local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n'
        vim.system(command_of(), { stdin = text, text = true }, function(result) vim.schedule(function() apply(result) end) end)
    end

    if plan.includes == 0 or failed[plan.key] then return full() end

    if vim.uv.fs_stat(plan.pch) and not building[plan.key] then -- Not while it is being written
        vim.system(command_of({ '-include-pch', plan.pch }), { stdin = plan.body, text = true }, function(result)
            vim.schedule(function()
                if (result.stderr or ''):find('precompiled header', 1, true) then -- Out of date: a header changed
                    os.remove(plan.pch)
                    return full()
                end
                apply(result)
            end)
        end)
        return
    end

    full() -- First time: the complete check (slow), the precompiled header is built next to it
    build_pch(plan)
end

-- The precompiled header is prepared when the file is opened, the first check is then fast
function M.prewarm(buf)
    local filetype = vim.bo[buf].filetype
    if (filetype ~= 'c' and filetype ~= 'cpp') or vim.api.nvim_buf_get_name(buf) == '' then return end
    if vim.fn.executable(filetype == 'c' and 'clang' or 'clang++') ~= 1 then return end
    project.prepare(vim.api.nvim_buf_get_name(buf)) -- List of the headers of the project, in the background
    -- One step at a time with a pause between them (each is a few tens of ms): nothing is felt if a key is typed meanwhile
    local function step(delay, action)
        vim.defer_fn(function()
            if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_get_current_buf() == buf and vim.fn.mode() == 'n' then pcall(action) end
        end, delay)
    end
    step(100, function() require('lazy').load({ plugins = { 'nvim-cmp' } }) end) -- Completion ready before the first insert
    step(300, function() require('matching.index').entries(buf) end)              -- Symbols of the file and its includes
    step(500, function() -- Queries of the documentation window (markdown), compiled before it opens for the first time
        for _, lang in ipairs({ 'markdown', 'markdown_inline' }) do
            pcall(vim.treesitter.language.add, lang)
            pcall(vim.treesitter.query.get, lang, 'highlights')
        end
    end)
    step(700, function()
        local sources = package.loaded['matching.sources']
        if sources then sources.prewarm(buf) end
    end)
    if #vim.lsp.get_clients({ bufnr = buf }) > 0 then return end -- clangd checks it: no clang run, no precompiled header
    local plan = plan_of(buf, filetype)
    if plan.includes > 0 then build_pch(plan) end
end

--------------------------------------------------------------------------------
-- Other languages: syntax errors (treesitter)
--------------------------------------------------------------------------------
-- 'word' -> spaces of the same width, with its (...) when it has some
local function blank_names(line, names)
    local parts, position = {}, 1
    while true do
        local start, finish = line:find('[%a_][%w_]*', position)
        if not start then break end
        if names[line:sub(start, finish)] then
            local arguments = line:match('^%s*%b()', finish + 1)
            if arguments then finish = finish + #arguments end
            table.insert(parts, line:sub(position, start - 1) .. string.rep(' ', finish - start + 1))
        else
            table.insert(parts, line:sub(position, finish))
        end
        position = finish + 1
    end
    table.insert(parts, line:sub(position))
    return table.concat(parts)
end

-- C / C++: treesitter does not expand the macros, '_hot _nodiscard static int f()' or 'if (x) _unlikely {' were read as
-- syntax errors. The attribute macros are blanked out (same columns) and that text is parsed instead of the buffer
local function c_parser(buf, lang)
    local names = require('matching.index').attribute_macros(buf)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    for row, line in ipairs(lines) do
        if not line:match('^%s*#') then lines[row] = blank_names(line, names) end -- Not the #ifndef / #define lines
    end
    return pcall(vim.treesitter.get_string_parser, table.concat(lines, '\n'), lang)
end

local function run_syntax(buf, target)
    local diagnostics = {}
    local filetype = vim.bo[buf].filetype
    local ok, parser
    if filetype == 'c' or filetype == 'cpp' then
        ok, parser = c_parser(buf, filetype)
    else
        ok, parser = pcall(vim.treesitter.get_parser, buf)
    end
    local trees = ok and parser and parser:parse()
    if trees and trees[1] then
        local stack = { trees[1]:root() }
        while #stack > 0 and #diagnostics < 20 do
            local node = table.remove(stack)
            if node:type() == 'ERROR' or node:missing() then
                local row, col, end_row, end_col = node:range()
                table.insert(diagnostics, {
                    lnum = row, col = col, end_lnum = end_row, end_col = math.max(end_col, col + 1), source = 'treesitter',
                    severity = severity.ERROR, message = node:missing() and ('missing ' .. node:type()) or 'syntax error',
                })
            elseif node:has_error() then
                for child in node:iter_children() do table.insert(stack, child) end
            end
        end
    end
    vim.diagnostic.set(target or namespace, buf, diagnostics)
end

--------------------------------------------------------------------------------
-- Run, toggle
--------------------------------------------------------------------------------
local function clang_available(filetype)
    return (filetype == 'c' or filetype == 'cpp') and vim.fn.executable(filetype == 'c' and 'clang' or 'clang++') == 1
end

-- A language server checks the buffer (clangd, ts_ls, rust-analyzer, pyright...): its diagnostics are the reference,
-- the checks of this file would only repeat them (or contradict them: a treesitter that does not know the macros)
local function server_checks(buf)
    return #vim.lsp.get_clients({ bufnr = buf }) > 0
end

local function checkable(buf)
    return M.enabled and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == '' and vim.api.nvim_buf_get_name(buf) ~= ''
        and not server_checks(buf)
end

-- Syntax errors at once (treesitter, a few milliseconds) while clang is still working. Only when clang will run: with
-- an unchanged buffer its check is skipped, and nothing would replace these quick results
function M.quick(buf)
    if checkable(buf) and clang_available(vim.bo[buf].filetype) and checked[buf] ~= vim.api.nvim_buf_get_changedtick(buf) then
        run_syntax(buf, fast_namespace)
    end
end

function M.run(buf, force)
    buf = buf or vim.api.nvim_get_current_buf()
    if not checkable(buf) then return end
    local filetype = vim.bo[buf].filetype
    if clang_available(filetype) then
        local tick = vim.api.nvim_buf_get_changedtick(buf)
        if not force and checked[buf] == tick then return end -- Nothing changed since the last check
        -- Never cancelled: a check that is running finishes (its result is shown), then one more runs if the buffer changed
        if jobs[buf] then jobs[buf] = 'again' return end
        jobs[buf] = 'running'
        checked[buf] = tick
        run_clang(buf, filetype, function()
            local again = jobs[buf] == 'again'
            jobs[buf] = nil
            if again and vim.api.nvim_buf_is_valid(buf) then M.run(buf) end
        end)
    else
        run_syntax(buf)
    end
end

local function debounce(timers_of, buf, wait, action)
    timers_of[buf] = timers_of[buf] or vim.uv.new_timer()
    timers_of[buf]:stop()
    timers_of[buf]:start(wait, 0, vim.schedule_wrap(function()
        if vim.api.nvim_buf_is_valid(buf) then action(buf) end
    end))
end

local function schedule(buf)
    if not M.enabled then return end
    debounce(fast_timers, buf, 100, M.quick)
    debounce(timers, buf, delay, function(target) M.run(target) end)
end

function M.toggle()
    M.enabled = not M.enabled
    vim.diagnostic.enable(M.enabled)
    if M.enabled then
        M.quick(vim.api.nvim_get_current_buf())
        M.run(nil, true)
    else
        vim.diagnostic.reset(namespace)
        vim.diagnostic.reset(fast_namespace)
        checked = {} -- The other buffers lost their results: checked again when they are shown (not skipped as unchanged)
    end
    vim.cmd('redraw')
    vim.api.nvim_echo({ { 'Diagnostics ' .. (M.enabled and 'ON' or 'OFF'), M.enabled and 'DiagnosticOk' or 'WarningMsg' } }, true, {})
end

function M.setup()
    vim.diagnostic.enable(false)
    project.on_index(function() -- The headers of the project are listed: the includes that were not found are checked again
        if not M.enabled then return end
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(buf) then
                failed = {}
                M.run(buf, true)
            end
        end
    end)
    vim.diagnostic.config({
        virtual_text = { prefix = '●', spacing = 2 },
        underline = true,
        severity_sort = true,
        update_in_insert = true,
        signs = {
            text = { [severity.ERROR] = '✖', [severity.WARN] = '▲', [severity.INFO] = '●', [severity.HINT] = '·' },
            linehl = {
                [severity.ERROR] = 'DiagLineError', [severity.WARN] = 'DiagLineWarn',
                [severity.INFO] = 'DiagLineInfo', [severity.HINT] = 'DiagLineHint',
            },
        },
    })
    set_highlights()

    local group = vim.api.nvim_create_augroup('Checks', { clear = true })
    vim.api.nvim_create_autocmd('ColorScheme', { group = group, callback = set_highlights })
    vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'BufEnter', 'BufWritePost', 'InsertLeave' }, {
        group = group,
        callback = function(args)
            -- Back to a file (Ctrl+E, Ctrl+T, :e...): checked again even when it did not change, its headers may have
            if args.event == 'BufEnter' then checked[args.buf] = nil end
            schedule(args.buf)
        end,
    })
    -- A server starts checking the buffer: what this file found steps aside. It stops (crash, :LspStop): checked here again
    vim.api.nvim_create_autocmd('LspAttach', {
        group = group,
        callback = function(args)
            vim.diagnostic.reset(namespace, args.buf)
            vim.diagnostic.reset(fast_namespace, args.buf)
        end,
    })
    vim.api.nvim_create_autocmd('LspDetach', {
        group = group,
        callback = function(args)
            vim.defer_fn(function() -- After the client left the list of the buffer
                if vim.api.nvim_buf_is_valid(args.buf) then
                    checked[args.buf] = nil
                    M.run(args.buf, true)
                end
            end, 100)
        end,
    })
    vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile' }, { -- The precompiled header of the includes, in advance
        group = group,
        callback = function(args)
            vim.defer_fn(function()
                if vim.api.nvim_buf_is_valid(args.buf) then M.prewarm(args.buf) end
            end, 800)
        end,
    })
end

return M
