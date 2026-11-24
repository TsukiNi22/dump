local function InsertProtoPy()
    local proto = {
        "def ():",
        "    pass",
    }
    local row = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_set_lines(0, row, row, false, proto)
end

local function InsertProtoC()
    local proto = {
        "int ()",
        "{",
        "    if ()",
        "        return err_prog(PTR_ERR, KO, ERR_INFO);",
        "    return OK;",
        "}",
    }
    local row = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_set_lines(0, row, row, false, proto)
end

local function InsertProtoH()
    local filename = vim.fn.expand("%:t:r")
    local filename_upper = string.upper(filename)
    local proto = {
        "#ifndef " .. filename_upper .. "_H",
        "    #define " .. filename_upper .. "_H",
        "",
        "    //----------------------------------------------------------------//",
        "    /* INCLUDE */",
        "",
        "    /* type */",
        "    #include <stdbool.h>",
        "",
        "    //----------------------------------------------------------------//",
        "    /* DEFINE */",
        "",
        "    /* sample */",
        "    #define SAMPLE 0",
        "",
        "//----------------------------------------------------------------//",
        "/* PROTOTYPE */",
        "",
        "/* " .. filename .. " */",
        "void sample(void); // Error: none",
        "",
        "#endif /* " .. filename_upper .. "_H */",
    }
    local row = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_set_lines(0, row, row, false, proto)
end

local function InsertProtoCPP()
    local filename = vim.fn.expand("%:t:r")
    local proto = {
        "void " .. filename .. "::()",
        "{",
        "    /* Nothing */",
        "}",
    }
    local row = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_set_lines(0, row, row, false, proto)
end

local function InsertProtoHPP()
    local filename = vim.fn.expand("%:t:r")
    local filename_upper = string.upper(filename)
    local proto = {
        "#ifndef " .. filename_upper .. "_H",
        "    #define " .. filename_upper .. "_H",
        "",
        "    //----------------------------------------------------------------//",
        "    /* INCLUDE */",
        "",
        "    /* type */",
        "    #include <iostream>",
        "",
        "    //----------------------------------------------------------------//",
        "    /* DEFINE */",
        "",
        "    /* sample */",
        "    #define SAMPLE 0",
        "",
        "//----------------------------------------------------------------//",
        "/* CLASS */",
        "",
        "class " .. filename .. " {",
        "    private:",
        "        /* Nothing */",
        "",
        "    public:",
        "        // ---------- Pre-Function -------- //",
        "",
        "        // ------------ Function ---------- //",
        "",
        "        // ------------ Operator ---------- //",
        "        " .. filename ..  "& operator=(const " .. filename .. "& other) = delete;",
        "        " .. filename ..  "& operator=(" .. filename .. "&& other) = delete;",
        "",
        "        // ---------- Constructor --------- //",
        "        " .. filename .. "() = default;",
        "        " .. filename .. "(const " .. filename .. "& other) = delete;",
        "        " .. filename .. "(" .. filename .. "&& other) = delete;",
        "",
        "        // ----------- Destructor --------- //",
        "        ~" .. filename .. "() = default;",
        "};",
        "",
        "#endif /* " .. filename_upper .. "_H */",
    }
    local row = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_set_lines(0, row, row, false, proto)
end

local function InsertLines(proto)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_set_lines(0, row, row, false, proto)
end

-- JavaScript / TypeScript (the types written for TypeScript), React components for .jsx / .tsx
local function InsertProtoJS(ext)
    local typed = ext == "ts" or ext == "tsx" or ext == "mts" or ext == "cts"
    if ext == "jsx" or ext == "tsx" then
        local name = vim.fn.expand("%:t:r"):gsub("^%l", string.upper)
        InsertLines({
            "export function " .. name .. "(" .. (typed and "{ children }: { children?: React.ReactNode }" or "{ children }") .. ") {",
            "    return (",
            "        <div>{children}</div>",
            "    );",
            "}",
        })
        return
    end
    InsertLines({
        "export function " .. (typed and "(): void {" or "() {"),
        "    /* Nothing */",
        "}",
    })
end

local function InsertProtoRust()
    InsertLines({
        "pub fn () -> Result<(), Box<dyn std::error::Error>> {",
        "    Ok(())",
        "}",
    })
end

local js_exts = { js = true, jsx = true, mjs = true, cjs = true, ts = true, tsx = true, mts = true, cts = true }

local function InsertProto()
    local ext = vim.fn.expand("%:e")

    if js_exts[ext] then
        InsertProtoJS(ext)
    elseif ext == "rs" then
        InsertProtoRust()
    elseif ext == "py" then
        InsertProtoPy()
    elseif ext == "c" then
        InsertProtoC()
    elseif ext == "h" then
        InsertProtoH()
    elseif ext == "cpp" then
        InsertProtoCPP()
    elseif ext == "hpp" then
        InsertProtoHPP()
    else
        print("No Basic proto defined for this type of file: " .. ext)
    end
end

return function()
    InsertProto()
end
