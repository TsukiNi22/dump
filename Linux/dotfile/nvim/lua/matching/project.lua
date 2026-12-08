-- Where the headers of a C / C++ file are: the compile database (CMake, bear...), the usual folders (include, src...)
-- of the folders above the file, and as last resort a search of the file itself in the project, with or without CMake
-- (for the clang checks, the index and the configuration of clangd)
local M = {}

local markers = { '.git', 'compile_commands.json', 'CMakeLists.txt', 'Makefile', 'meson.build', 'Cargo.toml' }
local sub_dirs = { '', 'include', 'includes', 'inc', 'src', 'source', 'sources', 'headers', 'lib' }
local build_dirs = { '.', 'build', 'Build', 'build-debug', 'build-release', 'cmake-build-debug', 'cmake-build-release', 'out', '.build', 'bin' }

local db_cache = {}     -- compile_commands.json -> { mtime, flags, by_file }

local function is_file(path)
    local stat = vim.uv.fs_stat(path)
    return stat ~= nil and stat.type == 'file'
end

local function is_dir(path)
    local stat = vim.uv.fs_stat(path)
    return stat ~= nil and stat.type == 'directory'
end

-- Folders from the one of the file up to the root of the project
local function ancestors(file)
    local list = {}
    for dir in vim.fs.parents(vim.fs.normalize(file)) do
        table.insert(list, dir)
        if #list >= 12 or dir == '/' or dir == vim.uv.os_homedir() then break end
    end
    return list
end

-- Root of the project: the highest folder with a .git, else with a build file, else a few levels above the file
function M.root(file)
    local list = ancestors(file)
    for _, wanted in ipairs({ { '.git' }, { 'compile_commands.json', 'CMakeLists.txt', 'Makefile', 'meson.build', 'Cargo.toml' } }) do
        local found
        for _, dir in ipairs(list) do
            for _, marker in ipairs(wanted) do
                if vim.uv.fs_stat(dir .. '/' .. marker) then found = dir end
            end
        end
        if found then return found end
    end
    return list[math.min(#list, 3)] or vim.fn.getcwd()
end

--------------------------------------------------------------------------------
-- Compile database
--------------------------------------------------------------------------------
local function split_command(command)
    local words = {}
    for word in command:gmatch('%S+') do table.insert(words, word) end
    return words
end

-- -I / -isystem / -D / -std of one compile command (relative paths are relative to its directory)
local function flags_of(entry, flags)
    local words = entry.arguments or split_command(entry.command or '')
    local index = 1
    while index <= #words do
        local word = words[index]
        local kind, value = word:match('^(%-I)(.+)$')
        if not kind then kind, value = word:match('^(%-isystem)(.+)$') end
        if not kind and (word == '-I' or word == '-isystem' or word == '-iquote') then
            kind, value = word, words[index + 1]
            index = index + 1
        end
        if kind and value then
            if value:sub(1, 1) ~= '/' then value = (entry.directory or '') .. '/' .. value end
            table.insert(flags, kind == '-iquote' and '-I' or kind)
            table.insert(flags, vim.fs.normalize(value))
        elseif word:match('^%-D') or word:match('^%-std=') then
            table.insert(flags, word)
        end
        index = index + 1
    end
end

local function load_db(path)
    local stat = vim.uv.fs_stat(path)
    if not stat then return end
    local cached = db_cache[path]
    if cached and cached.mtime == stat.mtime.sec then return cached end
    local file = io.open(path, 'r')
    if not file then return end
    local ok, entries = pcall(vim.json.decode, file:read('*a'))
    file:close()
    if not ok or type(entries) ~= 'table' then return end
    cached = { mtime = stat.mtime.sec, all = {}, by_file = {}, by_dir = {} }
    local seen = {}
    for _, entry in ipairs(entries) do
        local name = entry.file and (entry.file:sub(1, 1) == '/' and entry.file or (entry.directory or '') .. '/' .. entry.file)
        if name then
            local flags = {}
            flags_of(entry, flags)
            name = vim.fs.normalize(name)
            cached.by_file[name] = flags
            cached.by_dir[vim.fs.dirname(name)] = cached.by_dir[vim.fs.dirname(name)] or flags
            for index = 1, #flags - 1, 2 do -- Only the pairs -I dir, -isystem dir
                local key = flags[index] .. ' ' .. flags[index + 1]
                if flags[index]:match('^%-[Ii]') and not seen[key] then
                    seen[key] = true
                    table.insert(cached.all, flags[index])
                    table.insert(cached.all, flags[index + 1])
                end
            end
        end
    end
    db_cache[path] = cached
    return cached
end

-- compile_commands.json of the project (in the root or in the usual build folders, also above the file)
local db_path_cache = {} -- folder of the file -> { time, path | false }

function M.compile_db(file)
    local folder = vim.fs.dirname(file)
    local cached = db_path_cache[folder]
    if cached and os.time() - cached.time < 5 then return cached.path or nil end
    local path = M.find_compile_db(file)
    db_path_cache[folder] = { time = os.time(), path = path or false }
    return path
end

function M.find_compile_db(file)
    local roots = ancestors(file)
    for _, root in ipairs(roots) do
        for _, build in ipairs(build_dirs) do
            local path = root .. '/' .. build .. '/compile_commands.json'
            if is_file(path) then return path end
        end
        for _, build in ipairs(vim.fn.glob(root .. '/{build,cmake-build}*/compile_commands.json', false, true)) do
            return build
        end
        if vim.uv.fs_stat(root .. '/.git') then break end
    end
end

-- Flags of the file (exact entry, else the same folder, else every include folder of the project for a header)
local function db_flags(file)
    local path = M.compile_db(file)
    local db = path and load_db(path)
    if not db then return {} end
    file = vim.fs.normalize(file)
    if db.by_file[file] then return db.by_file[file] end
    local dir = vim.fs.dirname(file)
    if db.by_dir[dir] then return db.by_dir[dir] end
    return db.all
end

--------------------------------------------------------------------------------
-- Without compile database
--------------------------------------------------------------------------------
-- The folders one level below a folder (include/<project>/, src/<module>/...): no hidden / build / dependency folder
local function child_dirs(path)
    local list = {}
    local handle = vim.uv.fs_scandir(path)
    while handle do
        local name, kind = vim.uv.fs_scandir_next(handle)
        if not name then break end
        local child = path .. '/' .. name
        if kind == 'link' then kind = is_dir(child) and 'directory' or kind end
        if kind == 'directory' and name:sub(1, 1) ~= '.' and not name:match('^[Bb]uild') and name ~= 'node_modules' then
            table.insert(list, child)
        end
    end
    table.sort(list)
    return list
end

-- Candidates: include, src... of every folder above the file (nearest first), and the folders right below them
-- (include/libasmatic/, src/array/...): works without CMake / Makefile
local function guessed_dirs(file)
    local dirs, root = {}, M.root(file)
    local function add(path)
        if not vim.tbl_contains(dirs, path) then table.insert(dirs, path) end
    end
    for _, dir in ipairs(ancestors(file)) do
        for _, sub in ipairs(sub_dirs) do
            local path = sub == '' and dir or (dir .. '/' .. sub)
            if sub == '' then
                add(path)
            elseif is_dir(path) then
                add(path)
                for _, child in ipairs(child_dirs(path)) do add(child) end
            end
        end
        if dir == root then break end -- Not above the project
    end
    return dirs
end

--------------------------------------------------------------------------------
-- Folders given to the compiler by the build files (CMake, Ninja, Makefile): -I dir / -Idir / -isystem dir
--------------------------------------------------------------------------------
local function words_of(text)
    local words = {}
    for word in text:gmatch('%S+') do table.insert(words, (word:gsub('^["\']', ''):gsub('["\']$', ''))) end
    return words
end

-- base: folder the relative paths are relative to; a path with a variable ($(DIR), ${DIR}) is skipped
local function flag_dirs(words, base, dirs)
    local index = 1
    while index <= #words do
        local word, value = words[index], nil
        if word == '-I' or word == '-isystem' or word == '-iquote' then
            value = words[index + 1]
            index = index + 1
        else
            value = word:match('^%-I(.+)$') or word:match('^%-isystem(.+)$') or word:match('^%-iquote(.+)$')
        end
        if value and not value:find('[$`()]') then
            if value:sub(1, 1) ~= '/' then value = base .. '/' .. value end
            value = vim.fs.normalize(value)
            if is_dir(value) and not vim.tbl_contains(dirs, value) then table.insert(dirs, value) end
        end
        index = index + 1
    end
end

local function read_lines(path)
    local file = io.open(path, 'r')
    if not file then return {} end
    local lines = {}
    for line in file:lines() do table.insert(lines, line) end
    file:close()
    return lines
end

-- The compiler flags of the build folders (CMake: CMakeFiles/*/flags.make, Ninja: build.ninja: the -I of every language,
-- NASM included, which has no compile_commands.json) and of the Makefile of the root (-I written in its variables)
local build_flags_cache = {} -- root -> { time, dirs }

local function build_flag_dirs(root)
    local cached = build_flags_cache[root]
    if cached and os.time() - cached.time < 5 then return cached.dirs end
    local dirs = {}
    for _, build in ipairs(build_dirs) do
        local base = build == '.' and root or (root .. '/' .. build)
        for _, path in ipairs(vim.fn.glob(base .. '/CMakeFiles/*/flags.make', false, true)) do
            for _, line in ipairs(read_lines(path)) do
                local value = line:match('^%w+_INCLUDES%s*=%s*(.*)$')
                if value then flag_dirs(words_of(value), base, dirs) end
            end
        end
        local ninja = base .. '/build.ninja'
        if is_file(ninja) then
            for _, line in ipairs(read_lines(ninja)) do
                local value = line:match('^%s*INCLUDES%s*=%s*(.*)$')
                if value then flag_dirs(words_of(value), base, dirs) end
            end
        end
    end
    local makefiles = { root .. '/Makefile', root .. '/makefile', root .. '/GNUmakefile' }
    vim.list_extend(makefiles, vim.fn.glob(root .. '/*.mk', false, true))
    for _, path in ipairs(makefiles) do
        if is_file(path) then
            for _, line in ipairs(read_lines(path)) do
                if not line:match('^%s*#') and (line:find('-I', 1, true) or line:find('-isystem', 1, true)) then
                    flag_dirs(words_of(line), root, dirs)
                end
            end
        end
    end
    build_flags_cache[root] = { time = os.time(), dirs = dirs }
    return dirs
end

-- Headers of the project, listed once in the background (rg, else git, else find): basename -> paths. A lookup never
-- waits for it: before the list is ready nothing is found, and `on_index` tells when to check again
local indexes = {} -- root -> { map, time, building }
local listeners = {}

function M.on_index(callback) table.insert(listeners, callback) end

local function index_command(root)
    local globs = '*.{h,hpp,hh,hxx,H,tpp,ipp,inc,mac}'
    if vim.fn.executable('rg') == 1 then return { 'rg', '--files', '--no-messages', '-g', globs, root } end
    if vim.uv.fs_stat(root .. '/.git') and vim.fn.executable('git') == 1 then
        return { 'git', '-C', root, 'ls-files', '--cached', '--others', '--exclude-standard', '*.h', '*.hpp', '*.hh', '*.hxx', '*.tpp', '*.ipp', '*.inc', '*.mac' }
    end
    return { 'find', root, '(', '-name', '.git', '-o', '-name', 'node_modules', '-o', '-name', 'build', ')', '-prune', '-o',
        '-type', 'f', '(', '-name', '*.h', '-o', '-name', '*.hpp', '-o', '-name', '*.hh', '-o', '-name', '*.hxx', '-o', '-name', '*.inc', '-o', '-name', '*.mac', ')', '-print' }
end

local function build_index(root)
    local index = indexes[root] or { map = {}, time = 0 }
    indexes[root] = index
    if index.building then return end
    index.building = true
    vim.system(index_command(root), { text = true }, function(result)
        vim.schedule(function()
            local map = {}
            for path in (result.stdout or ''):gmatch('[^\n]+') do
                if path:sub(1, 1) ~= '/' then path = root .. '/' .. path end
                if not path:find('/build[^/]*/') and not path:find('/%.[^/]+/') then -- No build / hidden folders
                    local name = path:match('[^/]+$')
                    map[name] = map[name] or {}
                    table.insert(map[name], path)
                end
            end
            index.map, index.time, index.building, index.ready = map, os.time(), nil, true
            for _, callback in ipairs(listeners) do callback() end
        end)
    end)
end

function M.prepare(file) -- At the opening of a file: the list is ready before the first check
    local root = M.root(file)
    if not indexes[root] then build_index(root) end
end

-- Folder to give to -I so that `#include "<include>"` is found
local function search_include(root, include)
    local index = indexes[root]
    if not index then build_index(root) return end
    local name = include:match('[^/]+$')
    for _, path in ipairs(index.map[name] or {}) do
        if path:sub(-#include - 1) == '/' .. include then return path:sub(1, #path - #include - 1) end
    end
    if not index.building and os.time() - index.time > 20 then build_index(root) end -- A new header may exist now
end

-- Folder where the file of an #include is found, nil when it is not in the project
function M.find_include(file, include)
    for _, dir in ipairs(guessed_dirs(file)) do
        if is_file(dir .. '/' .. include) then return dir end
    end
    return search_include(M.root(file), include)
end

-- Every folder to search the headers of a file in (the project only, the system ones are known by the compiler)
function M.dirs(file, includes)
    local dirs = guessed_dirs(file)
    for _, dir in ipairs(build_flag_dirs(M.root(file))) do -- The -I of CMake / Ninja / the Makefile
        if not vim.tbl_contains(dirs, dir) then table.insert(dirs, dir) end
    end
    for _, include in ipairs(includes or {}) do
        local found = false
        for _, dir in ipairs(dirs) do
            if is_file(dir .. '/' .. include) then found = true break end
        end
        if not found then
            local dir = search_include(M.root(file), include)
            if dir and not vim.tbl_contains(dirs, dir) then table.insert(dirs, 1, dir) end
        end
    end
    return dirs
end

-- Full path of the file an include names (the language does not matter: C, C++, NASM %include, GAS .include), nil when
-- it is not found: absolute / ~ path, next to the file, then every folder of M.dirs
function M.resolve(file, include)
    if include:sub(1, 1) == '~' then include = vim.uv.os_homedir() .. include:sub(2) end
    if include:sub(1, 1) == '/' then return is_file(include) and vim.fs.normalize(include) or nil end
    local here = vim.fs.dirname(file) .. '/' .. include
    if is_file(here) then return vim.fs.normalize(here) end
    for _, dir in ipairs(M.dirs(file, { include })) do
        if is_file(dir .. '/' .. include) then return vim.fs.normalize(dir .. '/' .. include) end
    end
end

--------------------------------------------------------------------------------
-- Configuration of asm-lsp (NASM errors): the folders of the project as -I of nasm, in a copy of the global config
--------------------------------------------------------------------------------
-- global_home: folder given as XDG_CONFIG_HOME with asm-lsp/.asm-lsp.toml inside; returns the one to use for the root
function M.asm_lsp_home(root, global_home)
    local source = global_home .. '/asm-lsp/.asm-lsp.toml'
    local lines = read_lines(source)
    local text = table.concat(lines, '\n')
    local flags = text:match('compile_flags_txt%s*=%s*%[(.-)%]')
    if not flags then return global_home end
    local extra = {}
    for _, dir in ipairs(M.dirs(root .. '/x')) do
        table.insert(extra, '"-I", "' .. dir:gsub('[\\"]', '\\%0') .. '/"')
    end
    if #extra == 0 then return global_home end
    local home = vim.fn.stdpath('cache') .. '/asm-lsp-' .. vim.fn.sha256(root):sub(1, 12)
    text = text:gsub('compile_flags_txt%s*=%s*%[.-%]', function()
        return 'compile_flags_txt = [' .. flags .. ', ' .. table.concat(extra, ', ') .. ']'
    end, 1)
    vim.fn.mkdir(home .. '/asm-lsp', 'p')
    vim.fn.writefile(vim.split(text, '\n'), home .. '/asm-lsp/.asm-lsp.toml')
    return home
end

--------------------------------------------------------------------------------
-- Configuration of clangd (its user config.yaml, given through XDG_CONFIG_HOME)
--------------------------------------------------------------------------------
-- Always: no "Included header X is not used directly" (the dispatch headers of libutils, Attribute.hpp -> c++20.hpp,
-- were all reported), the C++ files in C++20, the template files (.tpp...) read as C++
-- Without a compile database: the include / src folders of the project (clangd only knew the folder of the file and
-- fell back on its own standard, C++17: no std::source_location...), then the folders the #include lines need once
-- the headers of the project are listed
local cpp_files = [[.*\.(cpp|cc|cxx|c\+\+|C|hpp|hh|hxx|h\+\+|H|tpp|ipp|inl|txx|ixx|cppm)]]
local template_files = [[.*\.(tpp|ipp|inl|txx)]]
local clangd_states = {} -- root -> { home, fallback, dirs, seen }

local function yaml_list(items)
    local quoted = {}
    for _, item in ipairs(items) do table.insert(quoted, "'" .. item:gsub("'", "''") .. "'") end
    return '[' .. table.concat(quoted, ', ') .. ']'
end

local function write_clangd_config(state)
    local lines = {}
    local user = vim.fs.joinpath(vim.env.XDG_CONFIG_HOME or (vim.uv.os_homedir() .. '/.config'), 'clangd', 'config.yaml')
    local file = io.open(user, 'r') -- The config of the user stays first (its own fragments keep working)
    if file then
        vim.list_extend(lines, vim.split(file:read('*a'), '\n', { trimempty = true }))
        file:close()
        table.insert(lines, '---')
    end
    vim.list_extend(lines, { 'Diagnostics:', '  UnusedIncludes: None', '---', 'If:', "  PathMatch: '" .. template_files .. "'",
        'CompileFlags:', '  Add: [-xc++]' })
    if state.fallback then -- With a compile database its -std is kept (a C++23 project stays in C++23)
        vim.list_extend(lines, { '---', 'If:', "  PathMatch: '" .. cpp_files .. "'", 'CompileFlags:', '  Add: [-std=c++20]' })
        local flags = {}
        for _, dir in ipairs(state.dirs) do table.insert(flags, '-I' .. dir) end
        if #flags > 0 then vim.list_extend(lines, { '---', 'CompileFlags:', '  Add: ' .. yaml_list(flags) }) end
    end
    vim.fn.mkdir(state.home .. '/clangd', 'p')
    vim.fn.writefile(lines, state.home .. '/clangd/config.yaml')
end

local function add_clangd_dirs(state, dirs)
    local added = false
    for _, dir in ipairs(dirs) do
        if not state.seen[dir] then
            state.seen[dir] = true
            table.insert(state.dirs, dir)
            added = true
        end
    end
    return added
end

-- Folder to give to clangd as XDG_CONFIG_HOME for the project at root (fallback: no compile database)
function M.clangd_home(root, fallback)
    local state = clangd_states[root]
    if not state then
        state = { home = vim.fn.stdpath('cache') .. '/clangd-' .. vim.fn.sha256(root):sub(1, 12), dirs = {}, seen = {} }
        clangd_states[root] = state
    end
    state.fallback = fallback
    if fallback then add_clangd_dirs(state, M.dirs(root .. '/x')) end
    write_clangd_config(state)
    return state.home
end

-- The headers of the project are listed: the folders the #include lines of the opened files need are given to clangd
-- (it reads its config again before its next parse of a file)
local function update_clangd_dirs()
    local changed = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        local name = vim.api.nvim_buf_get_name(buf)
        local filetype = vim.bo[buf].filetype
        if vim.api.nvim_buf_is_loaded(buf) and name ~= '' and (filetype == 'c' or filetype == 'cpp') then
            for root, state in pairs(clangd_states) do
                if state.fallback and name:sub(1, #root + 1) == root .. '/' then
                    local includes = {}
                    for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 400, false)) do
                        local include = line:match('^%s*#%s*include%s*["<]([^">]+)[">]')
                        if include then table.insert(includes, include) end
                    end
                    if add_clangd_dirs(state, M.dirs(name, includes)) then changed[state] = true end
                end
            end
        end
    end
    for state in pairs(changed) do write_clangd_config(state) end
end
M.on_index(update_clangd_dirs)

--------------------------------------------------------------------------------
-- Options of the compiler
--------------------------------------------------------------------------------
-- Compiler options of the file: the ones of the compile database, else the folders found
local options_cache = {} -- key -> { time, options }

function M.options(file, includes, cpp)
    local key = file .. '\0' .. table.concat(includes or {}, '\0') .. (cpp and 'c' or '')
    local cached = options_cache[key]
    if cached and os.time() - cached.time < 3 then return cached.options end -- Called at each check: not recomputed each time
    local options = {}
    local flags = db_flags(file)
    local has_std = false
    for _, flag in ipairs(flags) do
        if flag:match('^%-std=') then has_std = true end
    end
    vim.list_extend(options, flags)
    for _, dir in ipairs(M.dirs(file, includes)) do vim.list_extend(options, { '-I', dir }) end
    if cpp and not has_std then table.insert(options, '-std=c++20') end
    options_cache[key] = { time = os.time(), options = options }
    return options
end

return M
