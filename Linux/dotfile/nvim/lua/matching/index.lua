-- Index of the symbols (functions, types, variables, members, macros) of the current C / C++ buffer and of its
-- #include files, with their signature and the comment written above them or at the end of their line (treesitter, no
-- language server). Only the #if / #ifdef branches the compiler keeps are read (matching/preproc.lua)
local project = require('matching.project')
local preproc = require('matching.preproc')
local doc = require('matching.doc')
local M = {}

local kinds_with_body = {
    class_specifier = true, struct_specifier = true, union_specifier = true, enum_specifier = true,
}
local containers = { -- Nodes that only hold declarations (#if / #ifdef: walk_branch)
    translation_unit = true, declaration_list = true, linkage_specification = true, preproc_else = true,
    template_declaration = true,
}
local declarator_wrappers = {
    function_declarator = true, pointer_declarator = true, reference_declarator = true, array_declarator = true,
    init_declarator = true, parenthesized_declarator = true,
}
local name_nodes = {
    identifier = true, field_identifier = true, type_identifier = true, operator_name = true, destructor_name = true,
}

local file_cache = {}   -- path -> { mtime, entries, includes }
local buffer_cache = {} -- buffer -> { tick, entries, includes }
local max_file_size = 400 * 1024

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function text_of(node, source) return vim.treesitter.get_node_text(node, source) end

local function squash(text) return (text:gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')) end

-- Text of a comment without its markers, nor the lines written for a tool ('// xstyle: ignore-next ...', NOLINT...)
local function clean_comment(text)
    local lines = {}
    for line in (text .. '\n'):gmatch('(.-)\n') do
        line = line:gsub('^%s*/%*+!?<?', ''):gsub('%*+/%s*$', ''):gsub('^%s*%*+ ?', ''):gsub('^%s*//[/!]?<? ?', '')
        if not doc.is_directive(line) then table.insert(lines, (line:gsub('%s+$', ''))) end
    end
    return vim.trim(table.concat(lines, '\n'))
end

-- The comments written right above a node (a comment only made of tool lines is skipped, the one above it is kept)
local function doc_above(node, source)
    local lines = {}
    local expected_row = node:start()
    local previous = node:prev_sibling()
    while previous and previous:type() == 'comment' do
        local start_row, _, end_row = previous:range()
        if end_row < expected_row - 1 then break end
        local text = clean_comment(text_of(previous, source))
        if text ~= '' then table.insert(lines, 1, text) end
        expected_row = start_row
        previous = previous:prev_sibling()
    end
    return table.concat(lines, '\n')
end

-- The comment at the end of the line of a node ('int _count; // Number of...', 'A = 1, // First...')
local function doc_after(node, source)
    local end_row = select(3, node:range())
    local next = node:next_sibling()
    while next and not next:named() and next:start() == end_row do next = next:next_sibling() end -- ',' ';'
    if next and next:type() == 'comment' and next:start() == end_row then return clean_comment(text_of(next, source)) end
    return ''
end

-- The comment of the line of the node describes it alone; above, it can be the label of a whole group ('/* tools */')
local function doc_of(node, source)
    local after = doc_after(node, source)
    if after ~= '' then return after end
    return doc_above(node, source)
end

-- '-1 // Error' -> '-1', 'Error' (the // comment of a #define is in its value for treesitter)
local function split_value(text)
    local quote = nil
    local index = 1
    while index <= #text do
        local char = text:sub(index, index)
        if quote then
            if char == '\\' then index = index + 1 elseif char == quote then quote = nil end
        elseif char == '"' or char == "'" then
            quote = char
        elseif text:sub(index, index + 1) == '//' or text:sub(index, index + 1) == '/*' then
            return vim.trim(text:sub(1, index - 1)), clean_comment(text:sub(index))
        end
        index = index + 1
    end
    return vim.trim(text), ''
end

local function declarator_name(node, source)
    while node do
        local type = node:type()
        if name_nodes[type] then return text_of(node, source) end
        if type == 'qualified_identifier' or type == 'template_function' then
            node = node:field('name')[1]
        elseif declarator_wrappers[type] then
            node = node:field('declarator')[1] or node:named_child(0)
        else
            return nil
        end
    end
end

local function is_function_declarator(node)
    while node do
        local type = node:type()
        if type == 'function_declarator' then return true end
        if not declarator_wrappers[type] then return false end
        node = node:field('declarator')[1] or node:named_child(0)
    end
    return false
end

local function signature_of(node, source)
    local text = text_of(node, source)
    text = text:match('^(.-)%s*{') or text -- Definition: up to the body
    text = text:gsub(';%s*$', '')
    text = squash(text)
    if #text > 180 then text = text:sub(1, 177) .. '...' end
    return text
end

--------------------------------------------------------------------------------
-- Parsing of a text
--------------------------------------------------------------------------------
local current_namespace = nil -- Innermost namespace being walked
local current_defines = nil   -- Macros defined at this point of the file (preproc.scope)
local current_uncertain = false -- Inside an #if whose value is unknown

local function add(out, entry, node, source, doc_node)
    if not entry.name:match('^[%a_][%w_]*$') then return end -- Operators, specializations, destructors...
    if entry.doc == nil then entry.doc = doc_of(doc_node or node, source) end
    entry.ns = current_namespace
    entry.line = node:start() + 1
    entry.uncertain = current_uncertain or nil
    table.insert(out, entry)
end

local walk
local handle

-- #if / #elif / #ifdef...: the body when the branch is compiled, else its #elif / #else (both when unknown)
local function walk_branch(node, source, out, owner, includes)
    local state = current_defines and preproc.branch_state(node, source, current_defines)
    if current_defines == nil then state = nil end
    local outer = current_uncertain
    if state == nil then current_uncertain = true end
    local alternative
    for child, field in node:iter_children() do
        if field == 'alternative' then
            alternative = child
        elseif state ~= false and child:named() and field ~= 'condition' and field ~= 'name' then
            handle(child, source, out, owner, includes)
        end
    end
    if alternative and state ~= true then handle(alternative, source, out, owner, includes) end
    current_uncertain = outer
end

local function walk_define(node, source, out)
    local name = node:field('name')[1]
    if not name then return end
    name = text_of(name, source)
    local params = node:field('parameters')[1]
    local value_node = node:field('value')[1]
    local value, comment = split_value(value_node and text_of(value_node, source) or '')
    value = squash(value:gsub('\\\n', ' '))
    if comment == '' then -- A /* */ comment after the value is a node of its own
        for child in node:iter_children() do
            if child:type() == 'comment' then comment = clean_comment(text_of(child, source)) end
        end
    end
    if current_defines then current_defines[name] = params and '' or value end -- Defined (the value of an object-like macro)
    local label = '#define ' .. name .. (params and text_of(params, source) or '') .. (value ~= '' and (' ' .. value) or '')
    if #label > 180 then label = label:sub(1, 177) .. '...' end
    local entry = { name = name, kind = 'macro', signature = label, value = value, function_like = params ~= nil }
    if comment ~= '' then entry.doc = comment end
    add(out, entry, node, source)
end

handle = function(node, source, out, owner, includes, doc_node)
    local type = node:type()

    if type == 'function_definition' then
        local name = declarator_name(node:field('declarator')[1], source)
        if name then
            add(out, { name = name, kind = owner and 'method' or 'function', owner = owner,
                signature = signature_of(node, source) }, node, source, doc_node)
        end

    elseif type == 'declaration' or type == 'field_declaration' then
        for _, declarator in ipairs(node:field('declarator')) do
            local name = declarator_name(declarator, source)
            if name then
                local is_function = is_function_declarator(declarator)
                local kind = is_function and (owner and 'method' or 'function') or (owner and 'member' or 'variable')
                add(out, { name = name, kind = kind, owner = owner, signature = signature_of(node, source) },
                    node, source, doc_node)
            end
        end
        local type_node = node:field('type')[1] -- struct Foo { ... } declared inside a declaration
        if type_node and kinds_with_body[type_node:type()] then handle(type_node, source, out, owner, includes) end

    elseif kinds_with_body[type] then
        local name_node = node:field('name')[1]
        local name = name_node and text_of(name_node, source)
        local body = node:field('body')[1]
        if name then
            add(out, { name = name, kind = 'type', owner = owner, signature = type:gsub('_specifier', '') .. ' ' .. name },
                node, source, doc_node)
        end
        if body then
            if type == 'enum_specifier' then
                for enumerator in body:iter_children() do
                    local enum_name = enumerator:type() == 'enumerator' and enumerator:field('name')[1]
                    if enum_name then
                        add(out, { name = text_of(enum_name, source), kind = 'constant', owner = name,
                            signature = squash(text_of(enumerator, source)) }, enumerator, source)
                    end
                end
            else
                walk(body, source, out, name or owner, includes)
            end
        end

    elseif type == 'type_definition' then
        for _, declarator in ipairs(node:field('declarator')) do
            local name = declarator_name(declarator, source)
            if name then
                add(out, { name = name, kind = 'type', signature = signature_of(node, source) }, node, source, doc_node)
            end
        end
        local type_node = node:field('type')[1]
        if type_node and kinds_with_body[type_node:type()] then handle(type_node, source, out, owner, includes) end

    elseif type == 'alias_declaration' then
        local name = node:field('name')[1]
        if name then
            add(out, { name = text_of(name, source), kind = 'type', signature = signature_of(node, source) },
                node, source, doc_node)
        end

    elseif type == 'preproc_def' or type == 'preproc_function_def' then
        walk_define(node, source, out)

    elseif type == 'preproc_call' then -- #undef NAME: the #if below see it undefined
        local directive = node:field('directive')[1]
        local argument = node:field('argument')[1]
        if current_defines and directive and argument and text_of(directive, source) == '#undef' then
            current_defines[vim.trim(text_of(argument, source))] = false
        end

    elseif type == 'preproc_if' or type == 'preproc_elif' or type == 'preproc_ifdef' or type == 'preproc_elifdef' then
        walk_branch(node, source, out, owner, includes)

    elseif type == 'preproc_include' then
        local path = node:field('path')[1]
        if path then
            local text = text_of(path, source)
            table.insert(includes, { open = text:sub(1, 1), path = text:sub(2, -2) })
        end

    elseif type == 'namespace_definition' then
        local name_node = node:field('name')[1]
        local name = name_node and text_of(name_node, source)
        local body = node:field('body')[1]
        local outer = current_namespace
        if name then
            for part in name:gmatch('[%w_]+') do -- namespace a::b { ... } holds a then b
                add(out, { name = part, kind = 'namespace', signature = 'namespace ' .. part }, node, source, doc_node)
                current_namespace = part
            end
        end
        if body then walk(body, source, out, owner, includes) end
        current_namespace = outer

    elseif containers[type] then
        walk(node, source, out, owner, includes, type == 'template_declaration' and node or nil)
    end
end

walk = function(node, source, out, owner, includes, doc_node)
    for child in node:iter_children() do
        if child:named() then handle(child, source, out, owner, includes, doc_node) end
    end
end

-- text -> entries, includes (predefined: macros known before the first line, nil = every branch of the #if read)
local function parse(text, lang, predefined)
    local ok, parser = pcall(vim.treesitter.get_string_parser, text, lang)
    if not ok then return {}, {} end
    local trees = parser:parse()
    if not trees or not trees[1] then return {}, {} end

    local out, includes = {}, {}
    current_defines = predefined and preproc.scope(predefined) or nil
    current_uncertain = false
    local walked, err = pcall(walk, trees[1]:root(), text, out, nil, includes)
    if not walked then M.last_error = err end
    current_defines, current_uncertain = nil, false
    return out, includes
end

-- Macros of the compiler for a buffer (its language, its -std and -D of the compile database), and their key
local function predefined_of(buf, lang)
    local name = vim.api.nvim_buf_get_name(buf)
    local flags = name ~= '' and project.options(name, {}, lang == 'cpp') or {}
    return preproc.predefined(lang == 'cpp', flags)
end

--------------------------------------------------------------------------------
-- Include paths
--------------------------------------------------------------------------------
-- The include line being typed: filetype, text before the cursor -> open ('<' or '"'), typed path, any file (%incbin),
-- kind ('c', 'nasm', 'gas'); nil outside an include line
local include_kinds = { c = 'c', cpp = 'c', nasm = 'nasm', asm = 'gas', vmasm = 'gas' }
local include_patterns = {
    c = { { '^%s*#%s*include%s*([<"])([^<>"]*)$' } },
    nasm = { { '^%s*%%include%s*(["\'])([^"\']*)$' }, { '^%s*%%incbin%s*(["\'])([^"\']*)$', true } },
    gas = { { '^%s*%.include%s*(")([^"]*)$' }, { '^%s*%.incbin%s*(")([^"]*)$', true } },
}

function M.include_line(filetype, before)
    local kind = include_kinds[filetype]
    if not kind then return end
    for _, pattern in ipairs(include_patterns[kind]) do
        local open, path = before:match(pattern[1])
        if open then return kind == 'c' and open or '"', path, pattern[2] == true, kind end
    end
end

-- Folders an include is looked for in, nearest first: next to the file, the root of the project (not only the folder
-- Neovim was started in), its include / src folders and the ones below them, the -I of CMake / Makefile, the system
function M.include_dirs(open, buf)
    local cwd = vim.fn.getcwd()
    local name = buf and vim.api.nvim_buf_get_name(buf) or ''
    local file_dir = name ~= '' and vim.fn.fnamemodify(name, ':p:h') or vim.fn.expand('%:p:h')
    local root = project.root(file_dir .. '/x')
    local c_like = not buf or include_kinds[vim.bo[buf].filetype] == 'c'
    local dirs = {}
    local project_dirs = project.options(vim.fn.fnamemodify(file_dir .. '/x', ':p'), {}, false)
    if open == '"' then vim.list_extend(dirs, { file_dir, root, root .. '/include', root .. '/src', cwd, cwd .. '/include', cwd .. '/src' })
    else vim.list_extend(dirs, { root .. '/include', cwd .. '/include' }) end
    for index = 2, #project_dirs, 2 do -- Folders of the compile database / the include, src... above the file
        local dir = project_dirs[index]
        -- <...>: only the include folders, not every folder above the file
        if project_dirs[index - 1]:match('^%-[Ii]') and (open == '"' or dir:match('/inc[a-z]*$')) then table.insert(dirs, dir) end
    end
    if c_like then
        vim.list_extend(dirs, { '/usr/local/include', '/usr/include' })
        vim.list_extend(dirs, vim.fn.glob('/usr/include/c++/*', false, true)) -- C++ standard headers
    end
    local seen, unique = {}, {}
    for _, dir in ipairs(dirs) do
        if not seen[dir] then
            seen[dir] = true
            table.insert(unique, dir)
        end
    end
    return unique
end

-- Folders to list for the path typed up to its last '/': absolute (/usr/...), home (~/...), relative to the file and to
-- the root (./ ../), else every include folder
function M.include_scan_dirs(open, buf, sub)
    if sub:sub(1, 1) == '/' then return { sub } end
    if sub:sub(1, 2) == '~/' then return { vim.uv.os_homedir() .. '/' .. sub:sub(3) } end
    if sub:match('^%.%.?/') then
        local name = buf and vim.api.nvim_buf_get_name(buf) or ''
        local file_dir = name ~= '' and vim.fn.fnamemodify(name, ':p:h') or vim.fn.getcwd()
        return { file_dir .. '/' .. sub, project.root(file_dir .. '/x') .. '/' .. sub, vim.fn.getcwd() .. '/' .. sub }
    end
    local list = {}
    for _, base in ipairs(M.include_dirs(open, buf)) do table.insert(list, base .. '/' .. sub) end
    return list
end

-- from: folder of the file that holds the #include ("...": looked for next to it first, like the compiler does; a
-- header of libutils including "c++20.hpp" got the one of an older libutils installed in /usr/include otherwise)
local function resolve(include, buf, from)
    if include.open == '"' and from then
        local path = from .. '/' .. include.path
        local stat = vim.uv.fs_stat(path)
        if stat and stat.type == 'file' then return vim.fs.normalize(path), stat, from:find('^/usr') ~= nil end
    end
    for _, dir in ipairs(M.include_dirs(include.open, buf)) do
        local path = dir .. '/' .. include.path
        local stat = vim.uv.fs_stat(path)
        if stat and stat.type == 'file' then return path, stat, dir:find('^/usr') ~= nil end
    end
    local file = buf and vim.api.nvim_buf_get_name(buf) or ''
    local dir = file ~= '' and project.find_include(file, include.path) -- Not in the usual folders: searched in the project
    if dir then
        local path = dir .. '/' .. include.path
        return path, vim.uv.fs_stat(path), false
    end
end

-- A header is read once per set of predefined macros (C and C++ keep different branches of a shared .h)
local function file_entries(path, stat, lang, predefined, key)
    local cache_key = path .. '\0' .. (key or '')
    local cached = file_cache[cache_key]
    if cached and cached.mtime == stat.mtime.sec then return cached end
    local file = io.open(path, 'r')
    if not file then return { entries = {}, includes = {}, mtime = 0 } end
    local text = file:read('*a')
    file:close()
    local entries, includes = parse(text, lang, predefined)
    for _, entry in ipairs(entries) do entry.file = path end
    cached = { mtime = stat.mtime.sec, entries = entries, includes = includes }
    file_cache[cache_key] = cached
    return cached
end

--------------------------------------------------------------------------------
-- Entries of a buffer (itself + its includes)
--------------------------------------------------------------------------------
local function language_of(buf)
    local filetype = vim.bo[buf].filetype
    if filetype == 'c' or filetype == 'cpp' then return filetype end
end

function M.supported(buf) return language_of(buf or 0) ~= nil end

local follow_cache = {} -- buffer -> { signature, time, extra }: entries of the includes, resolved again only every few seconds
local running = {}      -- buffer -> true while the includes are read (in slices)

local function publish(buf, tick, entries, extra)
    local all = vim.list_extend({}, entries)
    vim.list_extend(all, extra)
    buffer_cache[buf] = { tick = tick, all = all }
    return all
end

-- Reading the includes (parsing the headers) is cut in slices of a few ms: the editor never waits for all of them. The
-- entries of the buffer alone (cheap) are given at once, the ones of the includes come when ready
local function rebuild(buf, lang)
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
    local predefined, key = predefined_of(buf, lang)
    local entries, includes = parse(text, lang, predefined)
    local name = vim.api.nvim_buf_get_name(buf)
    for _, entry in ipairs(entries) do entry.file = name end

    local signature = {}
    for _, include in ipairs(includes) do table.insert(signature, include.open .. include.path) end
    signature = table.concat(signature, '\n')

    local cached = follow_cache[buf]
    if cached and cached.signature == signature and os.time() - cached.time < 3 then
        return publish(buf, tick, entries, cached.extra) -- Same #include lines: no stat / read of the headers again
    end

    local previous = cached and cached.extra or {} -- Meanwhile the entries of the last reading
    local provisional = publish(buf, tick, entries, previous)
    if running[buf] then return provisional end
    running[buf] = true

    local extra = {}
    local slice_start = vim.uv.hrtime()
    local function follow_includes()
        local visited, files = { [name] = true }, 0
        local function follow(list, depth, from)
            for _, include in ipairs(list) do
                local path, stat, system = resolve(include, buf, from)
                -- System headers: one level, small, and without their private names (_M_...)
                if path and stat and not visited[path] and stat.size < max_file_size and files < 40
                    and (not system or depth == 1) then
                    visited[path] = true
                    files = files + 1
                    local file = file_entries(path, stat, lang, predefined, key)
                    for _, entry in ipairs(file.entries) do
                        if not (system and entry.name:sub(1, 1) == '_') then table.insert(extra, entry) end
                    end
                    if vim.uv.hrtime() - slice_start > 6e6 then coroutine.yield() end -- 6 ms at a time
                    -- 4 levels: a dispatch header (Attribute.hpp -> c++.hpp -> c++20.hpp) takes 2 of them
                    if depth < 4 then follow(file.includes, depth + 1, vim.fs.dirname(path)) end
                end
            end
        end
        follow(includes, 1, name ~= '' and vim.fs.dirname(name) or nil)
    end

    local worker = coroutine.create(follow_includes)
    local function pump()
        slice_start = vim.uv.hrtime()
        if not vim.api.nvim_buf_is_valid(buf) then running[buf] = nil return end
        local ok = coroutine.resume(worker)
        if ok and coroutine.status(worker) == 'suspended' then return vim.defer_fn(pump, 1) end
        running[buf] = nil
        follow_cache[buf] = { signature = signature, time = os.time(), extra = extra }
        if ok then publish(buf, tick, entries, extra) end
    end
    vim.defer_fn(pump, 1)
    return provisional
end

-- The buffer is parsed again only once the typing pauses (the previous result is used meanwhile): no parse per key
function M.entries(buf)
    buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
    local lang = language_of(buf)
    if not lang then return {} end

    local cached = buffer_cache[buf]
    if not cached then return rebuild(buf, lang) end
    if cached.tick == vim.api.nvim_buf_get_changedtick(buf) then return cached.all end

    if not cached.pending then
        cached.pending = true
        vim.defer_fn(function()
            if vim.api.nvim_buf_is_valid(buf) then rebuild(buf, lang) end
        end, 150)
    end
    return cached.all
end

-- Back to a buffer (Ctrl+E, Ctrl+T, :e...): its headers may have changed meanwhile, they are read again in the
-- background (the current entries are used meanwhile, the unchanged headers come from the cache of the files)
function M.refresh(buf)
    if follow_cache[buf] then follow_cache[buf].time = 0 end
    if buffer_cache[buf] then buffer_cache[buf].tick = -1 end
end

vim.api.nvim_create_autocmd('BufEnter', {
    group = vim.api.nvim_create_augroup('IndexRefresh', { clear = true }),
    callback = function(args) M.refresh(args.buf) end,
})

-- Entry by name (functions, types, macros...) for the help under the mouse: a compiled one before one under an unknown
-- #if, one with a comment before one without (the declaration of the header for a function of the .cpp), else the first
local function rank(entry) return (entry.uncertain and 0 or 2) + (entry.doc ~= '' and 1 or 0) end

function M.lookup(buf, name)
    local best
    for _, entry in ipairs(M.entries(buf)) do
        if entry.name == name and (not best or rank(entry) > rank(best)) then best = entry end
    end
    return best
end

-- Macros whose value only decorates a declaration or a statement ('_hot' -> [[gnu::hot]], '_unused' -> '',
-- '_thread_local' -> thread_local): the parse of treesitter breaks on them (it does not expand macros), the quick syntax
-- check blanks them out first. The attribute macros of libutils are known even before its headers are read
local decoration_words = {
    thread_local = true, _Thread_local = true, __thread = true, inline = true, __inline = true, __inline__ = true,
    static = true, constexpr = true, consteval = true, constinit = true, restrict = true, __restrict = true,
    __restrict__ = true, volatile = true, explicit = true, virtual = true, extern = true, _Noreturn = true,
    __extension__ = true, noexcept = true,
}
local known_attributes = {
    '_alignas', '_alloc_size', '_alloc_size_mul', '_assume', '_cold', '_ctor', '_deprecated', '_dtor', '_fallthrough',
    '_hidden', '_hot', '_legacy', '_likely', '_migration', '_noaddress', '_nodiscard', '_noinline', '_nonnull',
    '_noreturn', '_packed', '_read_only', '_thread_local', '_unlikely', '_unused', '_write_only',
}

local function is_decoration(value)
    value = value:gsub('%[%b[]%]', ' '):gsub('__attribute__%s*%b()', ' '):gsub('__declspec%s*%b()', ' ')
        :gsub('_?[Aa]lignas%s*%b()', ' '):gsub('noexcept%s*%b()', ' ')
    for word in value:gmatch('%S+') do
        if not decoration_words[word] then return false end
    end
    return true
end

function M.attribute_macros(buf)
    local names = {}
    for _, name in ipairs(known_attributes) do names[name] = true end
    for _, entry in ipairs(buffer_cache[buf] and buffer_cache[buf].all or {}) do
        if entry.kind == 'macro' and entry.value and not entry.name:match('_H$') and is_decoration(entry.value) then
            names[entry.name] = true
        end
    end
    return names
end

return M
