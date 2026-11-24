-- Help of a function / type / macro: signature and comment (from the file and its includes) under the mouse, or K
-- Assembly: instruction, register, system call (the one set in rax above a 'syscall'), directive, label, operator
-- ($, $$, %%, ..@...), number (its value in every base); GAS: its AT&T notations
-- Every other word (and what the index of C / C++ does not know: std::...): the language server of the buffer (clangd,
-- ts_ls, rust-analyzer, pyright...) shown in the same window, without the comments written for a tool (xstyle...)
local M = {}

local index = require('matching.index')
local asm = require('matching.asm')
local doc = require('matching.doc')
local delay = 350 -- Milliseconds of rest before the help appears

local timer = vim.uv.new_timer()
local float = nil  -- { win, word }
local request = 0  -- Number of the last question sent to a server (an older answer is dropped)

local function close()
    if float and vim.api.nvim_win_is_valid(float.win) then vim.api.nvim_win_close(float.win, true) end
    float = nil
end

local function syntax_of(buf)
    local filetype = vim.bo[buf].filetype
    if asm.filetypes[filetype] then return 'nasm' end
    if filetype == 'asm' then return 'gas' end
end

-- Word (or assembly token) at a 1-based column of the text: word, kind
local function word_at(buf, line, column)
    local text = vim.api.nvim_buf_get_lines(buf, line - 1, line, false)[1] or ''
    local syntax = syntax_of(buf)
    if syntax then return asm.token_at(text, column, syntax) end
    for start, finish in text:gmatch('()[%w_$]+()') do
        if column >= start and column < finish then return text:sub(start, finish - 1), 'word' end
    end
end

local function server_of(buf)
    return vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/hover' })[1]
end

local function supported(buf)
    return index.supported(buf) or syntax_of(buf) ~= nil or server_of(buf) ~= nil
end

-- Markdown help of this config (index of C / C++, assembly), nil when it does not know the word
local function own_help(buf, word, row, kind)
    local syntax = syntax_of(buf)
    if syntax == 'nasm' then return asm.help(buf, word, row, kind) end
    if syntax == 'gas' then return asm.gas_help(word, kind) end
    if not index.supported(buf) then return nil end
    local entry = index.lookup(buf, word)
    return entry and doc.markdown(entry)
end

-- Help of the language server at (row, column: 1-based), given to done(markdown or nil)
local function server_help(buf, row, column, done)
    local client = server_of(buf)
    if not client then return done(nil) end
    request = request + 1
    local id = request
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
    local character = vim.str_utfindex(line, client.offset_encoding or 'utf-16', math.min(column - 1, #line), false)
    local params = { textDocument = { uri = vim.uri_from_bufnr(buf) }, position = { line = row - 1, character = character } }
    client:request('textDocument/hover', params, function(err, result)
        if id ~= request then return end
        if err or not result or not result.contents then return done(nil) end
        local text = table.concat(vim.lsp.util.convert_input_to_markdown_lines(result.contents), '\n')
        text = vim.trim(doc.strip_directives(text))
        done(text ~= '' and text or nil)
    end, buf)
end

local function show(text, relative)
    local lines = vim.split(text, '\n')
    local width = 20
    for _, line in ipairs(lines) do width = math.max(width, vim.fn.strdisplaywidth(line)) end
    width = math.min(width, 80)
    for number, line in ipairs(lines) do
        if line:match('^%-%-%-+$') or line:match('^___+$') then lines[number] = ('─'):rep(width) end -- The rule of the markdown
    end
    local height = 0
    for _, line in ipairs(lines) do height = height + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / width)) end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = 'markdown'
    pcall(vim.treesitter.start, buf, 'markdown')
    local win = vim.api.nvim_open_win(buf, false, {
        relative = relative, row = 1, col = 0, width = width, height = math.min(height, 20),
        style = 'minimal', border = 'rounded', focusable = false, noautocmd = true,
    })
    vim.wo[win].wrap = true
    vim.wo[win].conceallevel = 2 -- Hides the markers of the markdown (```, **, `)
    return win
end

-- Help of the word under the mouse
local function show_at_mouse()
    local pos = vim.fn.getmousepos()
    if pos.winid == 0 or pos.line < 1 or pos.column < 1 then return end
    if float and pos.winid == float.win then return end

    local buf = vim.api.nvim_win_get_buf(pos.winid)
    if vim.bo[buf].buftype ~= '' or not supported(buf) then return end
    local word, kind = word_at(buf, pos.line, pos.column)
    if not word or (float and float.word == word) then return end

    close()
    local help = own_help(buf, word, pos.line, kind)
    if help then
        float = { win = show(help, 'mouse'), word = word }
        return
    end
    server_help(buf, pos.line, pos.column, function(text)
        local now = vim.fn.getmousepos()
        if not text or now.winid ~= pos.winid or now.line ~= pos.line or word_at(buf, now.line, now.column) ~= word then return end
        close()
        float = { win = show(text, 'mouse'), word = word }
    end)
end

local function on_move()
    local pos = vim.fn.getmousepos()
    if float and pos.winid ~= float.win and pos.winid ~= 0 then
        local buf = vim.api.nvim_win_get_buf(pos.winid)
        if word_at(buf, pos.line, pos.column) ~= float.word then close() end
    end
    timer:stop()
    timer:start(delay, 0, vim.schedule_wrap(show_at_mouse))
end

-- K: help of the word under the cursor (the server of the buffer when this config does not know it, the usual K when
-- there is no server)
local function on_key()
    local buf = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local word, kind
    if supported(buf) then word, kind = word_at(buf, cursor[1], cursor[2] + 1) end
    local help = word and own_help(buf, word, cursor[1], kind)
    if help then
        close()
        float = { win = show(help, 'cursor'), word = word }
        return
    end
    if not server_of(buf) then return vim.cmd('normal! K') end
    server_help(buf, cursor[1], cursor[2] + 1, function(text)
        local now = vim.api.nvim_win_get_cursor(0)
        if vim.api.nvim_get_current_buf() ~= buf or now[1] ~= cursor[1] or now[2] ~= cursor[2] then return end
        if not text then return vim.notify('No information available', vim.log.levels.INFO) end
        close()
        float = { win = show(text, 'cursor'), word = word or '' }
    end)
end

function M.setup()
    vim.o.mousemoveevent = true
    vim.keymap.set({ 'n', 'i', 'v' }, '<MouseMove>', on_move, { silent = true })
    vim.keymap.set('n', 'K', on_key, { silent = true })
    vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'InsertEnter', 'InsertLeave', 'BufLeave', 'WinScrolled' }, {
        group = vim.api.nvim_create_augroup('HoverHelp', { clear = true }),
        callback = close,
    })
end

return M
