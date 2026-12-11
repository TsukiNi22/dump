return {
    {
        'hrsh7th/nvim-cmp',
        event = { 'InsertEnter', 'CmdlineEnter' }, -- Not at start: the first insert / ':' / '/' loads it
        dependencies = {
            'hrsh7th/cmp-nvim-lsp',
            'hrsh7th/cmp-buffer',
            'hrsh7th/cmp-path',
            'hrsh7th/cmp-cmdline',
            'L3MON4D3/LuaSnip', -- For snippets
            'rafamadriz/friendly-snippets', -- Predefined snippet collection
        },
        config = function()
            local cmp = require('cmp')
            local luasnip = require('luasnip')

            -- A snippet is left as soon as the cursor goes out of it (or its text is deleted): Tab never jumps back
            -- to the placeholders of an old snippet elsewhere in the file
            luasnip.setup({
                region_check_events = 'CursorMoved,CursorMovedI,InsertEnter',
                delete_check_events = 'TextChanged,TextChangedI,InsertLeave',
            })

            -- Load friendly snippets
            -- After the first draw, and not for C / C++: their 800 ms of generic snippets froze the first completion (the [std] source
            -- already offers the skeletons of C / C++)
            vim.schedule(function() require("luasnip.loaders.from_vscode").lazy_load({ exclude = { 'c', 'cpp' } }) end)

            require('matching.sources').register()

            cmp.setup({
                snippet = {
                    expand = function(args)
                        require('luasnip').lsp_expand(args.body) -- Snippet engine
                    end,
                },
                mapping = cmp.mapping.preset.insert({
                    ['<C-b>'] = cmp.mapping.scroll_docs(-4),
                    ['<C-f>'] = cmp.mapping.scroll_docs(4),
                    ['<C-Space>'] = cmp.mapping.complete(),
                    ['<C-e>'] = cmp.mapping(function(fallback)
                        if not cmp.core.view:visible() then return fallback() end -- No menu: the usual Ctrl+E (file explorer)
                        require('matching.include_trigger').dismiss() -- No automatic menu again on this line
                        cmp.abort()
                    end, { 'i' }),
                    ['<CR>'] = cmp.mapping.confirm({ select = true }), -- Accept completion
                    ['<Tab>'] = cmp.mapping(function(fallback) -- Accepts the choice (like Enter), the arrows move in the menu
                        if cmp.visible() then
                            cmp.confirm({ select = true })
                        elseif luasnip.expand_or_locally_jumpable() then -- Only inside the current snippet
                            luasnip.expand_or_jump()
                        else
                            fallback()
                        end
                    end, { "i", "s" }),
                    ['<S-Tab>'] = cmp.mapping(function(fallback)
                        if luasnip.locally_jumpable(-1) then
                            luasnip.jump(-1)
                        else
                            fallback()
                        end
                    end, { "i", "s" }),
                }),
                performance = {
                    debounce = 8,          -- ms before the menu is refreshed after a source answered (default 60)
                    throttle = 8,
                    fetching_timeout = 80, -- A slow source is left behind instead of blocking the menu
                    max_view_entries = 25,
                },
                formatting = {
                    fields = { 'abbr', 'kind', 'menu' },
                    format = require('matching.sources').format, -- Tag of the source: [kw] [inc] [sym] [file]...
                },
                sorting = {
                    comparators = require('matching.sources').comparators(), -- Special sources first, then c2dmp-hsm
                },
                sources = {
                    { name = 'nvim_lsp' },
                    { name = 'include' },   -- #include "..." / <...>
                    { name = 'keywords' },  -- Keywords and #directives
                    { name = 'common' },    -- [std] main, control structures, usual includes and calls
                    { name = 'asm' },       -- Assembly: instructions, registers, system calls, snippets (with their doc)
                    { name = 'symbols', dup = 0, max_item_count = 300 }, -- Functions, types, variables of the file and of its includes
                    { name = 'members' },   -- After '.', '->' and '::'
                    { name = 'luasnip', max_item_count = 20 },
                    { name = 'path' },
                    { name = 'words', dup = 0, max_item_count = 200 },   -- Words of the file, after all the others
                },
            })

            -- cmp.visible(), cmp.complete()... wait up to 1 s (vim.wait) for the filtering of the menu to end before answering:
            -- while it waits no key is read, that was the freeze. The answer is given at once with the state of the moment.
            cmp.core.filter.sync = function() end

            -- Side of the menu: below the cursor when it fits, else above, else the side with the most room (the list is
            -- then shorter and scrolls). cmp only knows "can it fit below": the room is given to it through max_height
            local entries_view = require('cmp.view.custom_entries_view')
            local open_view = entries_view.open
            entries_view.open = function(self, offset, entries)
                local config = require('cmp.config').get()
                local row = require('cmp.utils.api').get_screen_cursor()[1]
                local bottom = vim.o.lines - vim.o.cmdheight - (vim.o.laststatus > 0 and 1 or 0)
                local below, above = bottom - row, row - 1
                local want = math.min(#entries, vim.o.pumheight > 0 and vim.o.pumheight or 10)
                local side = 'below'
                if below < want then
                    side = (above >= want or above > below) and 'above' or 'below'
                end
                config.view.entries.vertical_positioning = side
                config.window.completion.max_height = math.max(1, math.min(want, side == 'below' and below or above))
                return open_view(self, offset, entries)
            end

            -- The documentation window is built when the selection stays still, not for each entry passed over
            local docs_view = require('cmp.view.docs_view')
            local open_docs = docs_view.open
            local docs_timer = vim.uv.new_timer()
            -- The markdown of the documentation is only colored by the old syntax files there: the ** and ` stayed
            -- visible. They are hidden (cmp sets conceallevel = 2) and the bold text gets a color, once per window
            local function hide_markers(win)
                if not win or not vim.api.nvim_win_is_valid(win) or vim.w[win].doc_markers then return end
                vim.w[win].doc_markers = true
                vim.fn.matchadd('Conceal', [[\*\*]], 10, -1, { window = win, conceal = '' })
                vim.fn.matchadd('Conceal', [[`]], 10, -1, { window = win, conceal = '' })
                vim.fn.matchadd('Title', [[\*\*\zs[^*]\+\ze\*\*]], 9, -1, { window = win })
            end
            docs_view.open = function(self, e, view)
                docs_timer:stop()
                docs_timer:start(90, 0, vim.schedule_wrap(function()
                    if cmp.core.view:visible() then -- Not cmp.visible(): it blocks
                        open_docs(self, e, view)
                        hide_markers(self.window and self.window.win)
                    end
                end))
            end

            -- Nothing to propose when the only choices are the word already typed, exactly
            cmp.event:on('menu_opened', function()
                local entries = cmp.get_entries()
                local typed = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2]):match('[%w_]*$')
                if typed == '' or #entries == 0 then return end
                for _, entry in ipairs(entries) do
                    if entry:get_word() ~= typed then return end
                end
                vim.schedule(cmp.close)
            end)

            -- Use cmp for `/`, `?` and `:` command-line completions
            cmp.setup.cmdline({ '/', '?' }, {
                mapping = cmp.mapping.preset.cmdline(),
                sources = {
                    { name = 'buffer' }
                },
            })

            cmp.setup.cmdline(':', {
                mapping = cmp.mapping.preset.cmdline(),
                sources = cmp.config.sources({
                    { name = 'path' }
                }, {
                    { name = 'cmdline' }
                }),
            })
        end,
    },
    {
        'neovim/nvim-lspconfig', -- Required for LSP
        -- Only when such a file is opened
        ft = {
            'c', 'cpp', 'lua', 'asm', 'nasm', 'python', 'sh', 'bash', 'json', 'jsonc', 'yaml', 'markdown', 'cmake',
            'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'rust', 'html', 'css', 'scss', 'less', 'toml',
        },
        config = function()
            local capabilities = require('cmp_nvim_lsp').default_capabilities()

            -- Only the servers installed on the machine (no error at each file opened otherwise)
            local servers = {
                clangd = 'clangd',
                lua_ls = 'lua-language-server',
                asm_lsp = 'asm-lsp',
                asm_lsp_gas = 'asm-lsp',
                pyright = 'pyright-langserver',
                bashls = 'bash-language-server',
                jsonls = 'vscode-json-language-server',
                yamlls = 'yaml-language-server',
                marksman = 'marksman',
                neocmake = 'neocmakelsp',
                tsgo = 'tsc',                               -- JavaScript / TypeScript / React / Node: TypeScript 7 (native)
                ts_ls = 'typescript-language-server',       -- The same for a project that pins TypeScript 6 or older
                eslint = 'vscode-eslint-language-server',   -- Only in a project with an eslint config
                rust_analyzer = 'rust-analyzer',
                html = 'vscode-html-language-server',
                cssls = 'vscode-css-language-server',
                taplo = 'taplo',                            -- TOML (Cargo.toml...)
            }

            -- asm-lsp: one server per syntax, each with its global config (asm-lsp/<syntax>/asm-lsp/.asm-lsp.toml of
            -- this config, given through XDG_CONFIG_HOME; a .asm-lsp.toml at the root of a project still overrides it):
            --   NASM (.asm, .nasm, .inc): errors from nasm. Its completion is left out: the [asm] source already gives
            --     the instructions with their operands, the syscalls and the snippets (the same names twice otherwise)
            --   GAS (.s, .S, AT&T syntax): errors from gcc, with its completion
            -- The folders of the project (include/, src/ and below, the -I of CMake / Makefile) are given to nasm as -I in a
            -- copy of the config (matching/project.lua): %include "x/y.inc" is found from any folder
            local function asm_cmd(syntax)
                local home = vim.fn.stdpath('config') .. '/asm-lsp/' .. syntax
                return function(dispatchers, config)
                    local root = config.root_dir or vim.fn.getcwd()
                    local project_home = require('matching.project').asm_lsp_home(root, home)
                    return vim.lsp.rpc.start({ 'asm-lsp' }, dispatchers, { env = { XDG_CONFIG_HOME = project_home } })
                end
            end
            vim.lsp.config('asm_lsp', {
                cmd = asm_cmd('nasm'),
                filetypes = { 'nasm' },
                root_markers = { '.asm-lsp.toml', '.git', 'CMakeLists.txt', 'Makefile' },
                on_init = function(client) client.server_capabilities.completionProvider = nil end,
            })
            vim.lsp.config('asm_lsp_gas', {
                cmd = asm_cmd('gas'),
                filetypes = { 'asm', 'vmasm' },
                root_markers = { '.asm-lsp.toml', '.git' },
            })
            -- lua_ls: the Lua of Neovim (LuaJIT, the 'vim' global and its API known), no "undefined global vim"
            vim.lsp.config('lua_ls', {
                settings = {
                    Lua = {
                        runtime = { version = 'LuaJIT' },
                        workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME } },
                        telemetry = { enable = false },
                    },
                },
            })
            -- Python: the usual checks only (the strict mode flags every untyped value)
            vim.lsp.config('pyright', {
                settings = { python = { analysis = { typeCheckingMode = 'basic' } } },
            })
            -- JavaScript / TypeScript / React / Node: TypeScript 7 has its own server (`tsc --lsp`, native) and no more
            -- tsserver.js, the only thing ts_ls can drive ("Could not find a valid TypeScript installation"). A project with
            -- TypeScript 6 or older in its node_modules (or such a global one) gets ts_ls, any other one the native server
            -- The suggestions ("may be converted to an async function"...) are not shown as diagnostics, only the errors /
            -- warnings
            local without_hints = {
                ['textDocument/publishDiagnostics'] = function(err, result, ctx)
                    if result and result.diagnostics then -- Severity 4: hint
                        result.diagnostics = vim.tbl_filter(function(item) return item.severity ~= 4 end, result.diagnostics)
                    end
                    return vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx)
                end,
            }
            local function typescript_of(dir) -- { native } of the typescript package in dir, nil when there is none
                if not dir or not vim.uv.fs_stat(dir .. '/package.json') then return nil end
                return { native = vim.uv.fs_stat(dir .. '/lib/tsserver.js') == nil, dir = dir }
            end
            local global_tsc = vim.uv.fs_realpath(vim.fn.exepath('tsc'))
            local global_typescript = global_tsc and typescript_of((global_tsc:gsub('/bin/tsc$', '')))
            local function project_typescript(root) return root and typescript_of(root .. '/node_modules/typescript') end
            local function wants_native(root)
                local found = project_typescript(root) or global_typescript
                return found ~= nil and found.native
            end

            local ts_ls_root = vim.lsp.config.ts_ls.root_dir
            vim.lsp.config('ts_ls', {
                init_options = {
                    hostInfo = 'neovim',
                    preferences = { includeCompletionsForModuleExports = true, importModuleSpecifierPreference = 'shortest' },
                },
                settings = { completions = { completeFunctionCalls = true } },
                handlers = without_hints,
                root_dir = function(bufnr, on_dir)
                    ts_ls_root(bufnr, function(root)
                        if not wants_native(root) then on_dir(root) end
                    end)
                end,
            })
            local tsgo_root = vim.lsp.config.tsgo.root_dir
            vim.lsp.config('tsgo', {
                cmd = function(dispatchers, config)
                    local local_tsc = config.root_dir and (config.root_dir .. '/node_modules/.bin/tsc')
                    local program = (project_typescript(config.root_dir) and vim.fn.executable(local_tsc) == 1) and local_tsc or 'tsc'
                    return vim.lsp.rpc.start({ program, '--lsp', '--stdio' }, dispatchers)
                end,
                handlers = without_hints,
                root_dir = function(bufnr, on_dir)
                    tsgo_root(bufnr, function(root)
                        if wants_native(root) then on_dir(root) end
                    end)
                end,
            })
            -- Rust: the checks of clippy when it is installed (cargo check else), every feature of the crate known
            vim.lsp.config('rust_analyzer', {
                settings = {
                    ['rust-analyzer'] = {
                        check = { command = vim.fn.executable('cargo-clippy') == 1 and 'clippy' or 'check' },
                        cargo = { allFeatures = true },
                        procMacro = { enable = true },
                    },
                },
            })

            -- clangd marks the code of the #if / #else branches that are not compiled as a 'comment' token: the whole
            -- branch turned grey (strings, #define, #warning...) a moment after the file was shown. The group is
            -- emptied: treesitter keeps its colors there (again after each change of colorscheme)
            local function keep_inactive_colors()
                for _, group in ipairs({ '@lsp.type.comment', '@lsp.type.comment.c', '@lsp.type.comment.cpp' }) do
                    vim.api.nvim_set_hl(0, group, {})
                end
            end
            keep_inactive_colors()
            vim.api.nvim_create_autocmd('ColorScheme', {
                group = vim.api.nvim_create_augroup('LspInactiveColors', { clear = true }),
                callback = keep_inactive_colors,
            })

            -- Keys of the buffers with a server: gd / gD go to the definition / declaration (K, grr, grn, gra are the
            -- defaults of Neovim: hover, references, rename, code action)
            vim.api.nvim_create_autocmd('LspAttach', {
                group = vim.api.nvim_create_augroup('LspKeys', { clear = true }),
                callback = function(args)
                    local opts = { buffer = args.buf, silent = true }
                    vim.keymap.set('n', 'gd', vim.lsp.buf.definition, opts)
                    vim.keymap.set('n', 'gD', vim.lsp.buf.declaration, opts)
                end,
            })
            -- clangd: the compile database found (CMake, bear...) else the include / src folders above the file and C++20
            -- as flags, never the "header not used directly" warnings (its config.yaml: matching/project.lua)
            vim.lsp.config('clangd', {
                cmd = function(dispatchers, config)
                    local root = config.root_dir or vim.fn.getcwd()
                    local project = require('matching.project')
                    local command = {
                        'clangd', '--background-index', '--background-index-priority=low', '--header-insertion=never',
                        '--pch-storage=memory', '--clang-tidy=false', '--limit-results=100', '--malloc-trim',
                        '-j=' .. math.max(2, math.floor((vim.uv.available_parallelism() or 4) / 2)),
                    }
                    local db = project.compile_db(root .. '/x')
                    if db then table.insert(command, '--compile-commands-dir=' .. vim.fs.dirname(db)) end
                    local env = { XDG_CONFIG_HOME = project.clangd_home(root, db == nil) }
                    return vim.lsp.rpc.start(command, dispatchers, { env = env })
                end,
            })
            for server, cmd in pairs(servers) do
                if vim.fn.executable(cmd) == 1 then
                    vim.lsp.config(server, { capabilities = capabilities })
                    vim.lsp.enable(server)
                end
            end
        end,
    },
}
