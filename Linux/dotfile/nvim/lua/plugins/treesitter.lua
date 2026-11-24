return {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    lazy = false, -- The main branch doesn't support lazy-loading
    build = ":TSUpdate",
    config = function()
        -- Synchronous parse (as before Neovim 0.12): with the asynchronous one, the lines drawn while a parse runs get
        -- no color, and some were never drawn again once it ended (a whole file left white until a :redraw!). A parse
        -- takes ~15 ms after a change in a file of 800 lines
        vim.g._ts_force_sync_parsing = true
        -- jsonc: the json parser reads the comments too; React: jsx in the javascript parser, tsx has its own
        vim.treesitter.language.register('json', 'jsonc')
        vim.treesitter.language.register('javascript', 'javascriptreact')
        vim.treesitter.language.register('tsx', 'typescriptreact')

        -- Queries of this config instead of the installed ones (a file of the runtime path cannot replace a query that
        -- "inherits" another one): light C++ highlights, only the #define values injected for C / C++ (see queries/cpp/highlights.scm)
        local file = io.open(vim.fn.stdpath('config') .. '/queries/cpp/highlights.scm', 'r')
        if file then
            vim.treesitter.query.set('cpp', 'highlights', file:read('*a'))
            file:close()
        end
        -- Only the value of the #define is injected (numbers, keywords, strings and the comment after the value were left
        -- uncolored without it): the stock injections (printf formats, doxygen, regexes...) stay off for the speed
        local macro_values = '((preproc_arg) @injection.content (#set! injection.self))'
        vim.treesitter.query.set('cpp', 'injections', macro_values)
        vim.treesitter.query.set('c', 'injections', macro_values)

        -- Needs tree-sitter-cli + a C compiler (async, done once)
        vim.defer_fn(function() -- After the start: checking the parsers is not needed to display the first file
            require("nvim-treesitter").install({
                "c", "cpp", "python", "lua", "bash",
                "markdown", "make", "cmake", "json", "yaml",
                "javascript", "typescript", "tsx", "rust", "html", "css", "scss", "toml",
            })
        end, 1000)
        vim.api.nvim_create_autocmd("FileType", {
            pattern = {
                "c", "cpp", "python", "lua", "bash", "sh", "markdown", "make", "cmake", "json", "jsonc", "yaml",
                "javascript", "javascriptreact", "typescript", "typescriptreact", "rust", "html", "css", "scss", "toml",
            },
            callback = function(args)
                -- After the first draw: compiling the highlight query of C++ takes ~0.5 s the first time, the text must not wait for it
                vim.defer_fn(function()
                    if vim.api.nvim_buf_is_valid(args.buf) and vim.bo[args.buf].filetype ~= '' then
                        pcall(vim.treesitter.start, args.buf) -- Parser not installed yet -> default highlight
                    end
                end, 10)
            end,
        })
        -- Nothing opened at start: the queries of C / C++ are compiled while nobody types yet (the next file opens at once)
        vim.api.nvim_create_autocmd('VimEnter', {
            once = true,
            callback = function()
                if vim.fn.argc() > 0 then return end
                vim.defer_fn(function()
                    if vim.fn.mode() ~= 'n' then return end
                    for _, lang in ipairs({ 'c', 'cpp' }) do
                        pcall(vim.treesitter.language.add, lang)
                        pcall(vim.treesitter.query.get, lang, 'highlights')
                    end
                end, 400)
            end,
        })
    end,
}
