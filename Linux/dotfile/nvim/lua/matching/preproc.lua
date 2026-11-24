-- Preprocessor of the C / C++ index: the macros the compiler defines by itself (__cplusplus, __GNUC__, __linux__...)
-- and the value of an #if / #elif condition, so that only the branches really compiled are read (the c++20 header of a
-- dispatch #if, not the c++11 or the fallback one)
local M = {}

local predefined_cache = {} -- key -> { name = value }
local max_depth = 12        -- Macros expanded inside each other, at most

--------------------------------------------------------------------------------
-- Macros of the compiler
--------------------------------------------------------------------------------
-- Used when no compiler answers: the usual ones of clang / gcc on a Linux x86-64
local function fallback(cpp, std)
    local defines = {
        __STDC__ = '1', __GNUC__ = '4', __clang__ = '1', __linux__ = '1', __unix__ = '1', __x86_64__ = '1',
        __CHAR_BIT__ = '8', __SIZEOF_POINTER__ = '8', __SIZEOF_LONG__ = '8', __ORDER_LITTLE_ENDIAN__ = '1234',
        __BYTE_ORDER__ = '__ORDER_LITTLE_ENDIAN__',
    }
    local versions = { ['11'] = '201103L', ['14'] = '201402L', ['17'] = '201703L', ['20'] = '202002L', ['23'] = '202302L' }
    if cpp then
        defines.__cplusplus = versions[(std or ''):match('(%d%d)$') or '20'] or '202002L'
    else
        defines.__STDC_VERSION__ = '201710L'
    end
    return defines
end

local function compiler(cpp)
    for _, name in ipairs(cpp and { 'clang++', 'g++', 'c++' } or { 'clang', 'gcc', 'cc' }) do
        if vim.fn.executable(name) == 1 then return name end
    end
end

-- Macros defined before the first line of a file: those of the compiler for this language / standard, then the -D of
-- the compile database (flags: the options of project.options)
function M.predefined(cpp, flags)
    local std, extra = nil, {}
    for _, flag in ipairs(flags or {}) do
        if flag:match('^%-std=') then std = flag:sub(6)
        elseif flag:match('^%-D') then table.insert(extra, flag:sub(3)) end
    end
    table.sort(extra)
    local key = (cpp and 'c++' or 'c') .. '\0' .. (std or '') .. '\0' .. table.concat(extra, '\0')
    if predefined_cache[key] then return predefined_cache[key], key end

    local defines
    local program = compiler(cpp)
    if program then
        local command = { program, '-dM', '-E', '-x', cpp and 'c++' or 'c' }
        if std then table.insert(command, '-std=' .. std) end
        table.insert(command, '-')
        local ok, result = pcall(function() return vim.system(command, { stdin = '', text = true }):wait(2000) end)
        if ok and result and result.code == 0 then
            defines = {}
            for name, value in (result.stdout or ''):gmatch('#define ([%w_]+) ?([^\n]*)') do defines[name] = value end
        end
    end
    defines = defines or fallback(cpp, std)
    for _, define in ipairs(extra) do -- -DNAME=value, -DNAME (= 1)
        local name, value = define:match('^([%w_]+)=(.*)$')
        if name then defines[name] = value else defines[define] = '1' end
    end
    predefined_cache[key] = defines
    return defines, key
end

--------------------------------------------------------------------------------
-- Defines of a file being read: the predefined ones, then the #define / #undef met so far
--------------------------------------------------------------------------------
-- A #undef stores false: the predefined value is hidden
function M.scope(predefined)
    return setmetatable({}, { __index = predefined })
end

function M.is_defined(defines, name) return defines[name] ~= nil and defines[name] ~= false end

--------------------------------------------------------------------------------
-- Value of a condition: a number, or nil when it cannot be known (__has_include, a macro with arguments...)
--------------------------------------------------------------------------------
local bit = require('bit')

local function number_of(text)
    text = text:gsub("'", ''):gsub('[uUlLzZ]+$', '') -- 1'000'000, 202002L, 10ULL
    if text:match('^0[bB][01]+$') then return tonumber(text:sub(3), 2) end
    if text:match('^0[0-7]+$') then return tonumber(text, 8) end
    return tonumber(text)
end

local function truth(value) return value ~= nil and value ~= 0 end

local evaluate

-- Value of the text of an object-like macro
local function value_of_text(text, defines, depth)
    text = vim.trim(text or '')
    if text == '' or depth > max_depth then return nil end
    local literal = text:match('^%(?%s*(%d[%w\']*)%s*%)?$')
    if literal then return number_of(literal) end
    local name = text:match('^[%a_][%w_]*$')
    if name then
        if not M.is_defined(defines, name) then return 0 end
        return value_of_text(defines[name], defines, depth + 1)
    end
    local ok, parser = pcall(vim.treesitter.get_string_parser, '#if ' .. text .. '\n#endif\n', 'c')
    if not ok then return nil end
    local tree = parser:parse()[1]
    local node = tree and tree:root():named_child(0)
    if not node or node:type() ~= 'preproc_if' or node:has_error() then return nil end
    return evaluate(node:field('condition')[1], '#if ' .. text .. '\n#endif\n', defines, depth + 1)
end

local unary = {
    ['!'] = function(value) return value == 0 and 1 or 0 end,
    ['-'] = function(value) return -value end,
    ['+'] = function(value) return value end,
    ['~'] = function(value) return bit.bnot(value) end,
}

local binary = {
    ['+'] = function(a, b) return a + b end, ['-'] = function(a, b) return a - b end,
    ['*'] = function(a, b) return a * b end,
    ['/'] = function(a, b) return b ~= 0 and (a - a % b) / b or nil end,
    ['%'] = function(a, b) return b ~= 0 and a % b or nil end,
    ['<<'] = function(a, b) return a * 2 ^ b end, ['>>'] = function(a, b) return math.floor(a / 2 ^ b) end,
    ['<'] = function(a, b) return a < b and 1 or 0 end, ['>'] = function(a, b) return a > b and 1 or 0 end,
    ['<='] = function(a, b) return a <= b and 1 or 0 end, ['>='] = function(a, b) return a >= b and 1 or 0 end,
    ['=='] = function(a, b) return a == b and 1 or 0 end, ['!='] = function(a, b) return a ~= b and 1 or 0 end,
    ['&'] = function(a, b) return bit.band(a, b) end, ['|'] = function(a, b) return bit.bor(a, b) end,
    ['^'] = function(a, b) return bit.bxor(a, b) end,
}

evaluate = function(node, source, defines, depth)
    if not node or depth > max_depth then return nil end
    local type = node:type()
    local text = function(target) return vim.treesitter.get_node_text(target, source) end

    if type == 'number_literal' then return number_of(text(node)) end
    if type == 'char_literal' then
        local char = text(node):match("^'(.)'$")
        return char and char:byte() or nil
    end
    if type == 'identifier' then
        local name = text(node)
        if name == 'true' then return 1 elseif name == 'false' then return 0 end
        if not M.is_defined(defines, name) then return 0 end -- An unknown name is 0 in a condition
        return value_of_text(defines[name], defines, depth + 1)
    end
    if type == 'preproc_defined' then
        local name = node:named_child(0)
        return name and (M.is_defined(defines, text(name)) and 1 or 0) or nil
    end
    if type == 'parenthesized_expression' then return evaluate(node:named_child(0), source, defines, depth + 1) end
    if type == 'unary_expression' then
        local operator = node:field('operator')[1]
        local value = evaluate(node:field('argument')[1], source, defines, depth + 1)
        local apply = operator and unary[text(operator)]
        return (value ~= nil and apply) and apply(value) or nil
    end
    if type == 'binary_expression' then
        local operator = node:field('operator')[1]
        operator = operator and text(operator)
        local left = evaluate(node:field('left')[1], source, defines, depth + 1)
        -- && / ||: one known side can be enough ('0 && unknown' is 0, '1 || unknown' is 1)
        if operator == '&&' or operator == '||' then
            if operator == '&&' and left == 0 then return 0 end
            if operator == '||' and truth(left) then return 1 end
            local right = evaluate(node:field('right')[1], source, defines, depth + 1)
            if operator == '&&' then
                if right == 0 then return 0 end
                return (left ~= nil and right ~= nil) and 1 or nil
            end
            if truth(right) then return 1 end
            return (left ~= nil and right ~= nil) and 0 or nil
        end
        local right = evaluate(node:field('right')[1], source, defines, depth + 1)
        local apply = binary[operator]
        if left == nil or right == nil or not apply then return nil end
        return apply(left, right)
    end
    if type == 'conditional_expression' then
        local condition = evaluate(node:field('condition')[1], source, defines, depth + 1)
        if condition == nil then return nil end
        return evaluate(node:field(truth(condition) and 'consequence' or 'alternative')[1], source, defines, depth + 1)
    end
    return nil -- __has_include(...), __has_cpp_attribute(...), a macro with arguments...
end

-- State of a branch: true (compiled), false (left out) or nil (unknown: read as if it were compiled)
-- node: preproc_if / preproc_elif (condition) or preproc_ifdef / preproc_elifdef (#ifdef / #ifndef name)
function M.branch_state(node, source, defines)
    for child in node:iter_children() do
        if child:type() == 'ERROR' then return nil end -- A condition treesitter did not read (a ternary...)
    end
    local type = node:type()
    if type == 'preproc_ifdef' or type == 'preproc_elifdef' then
        local name = node:field('name')[1]
        if not name then return nil end
        local defined = M.is_defined(defines, vim.treesitter.get_node_text(name, source))
        local negated = node:child(0) and node:child(0):type():match('n?def$') == 'ndef'
        return negated and not defined or (not negated and defined)
    end
    local value = evaluate(node:field('condition')[1], source, defines, 0)
    if value == nil then return nil end
    return value ~= 0
end

return M
