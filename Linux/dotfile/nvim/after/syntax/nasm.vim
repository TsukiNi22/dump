" Additions to the NASM syntax of Neovim (syntax/nasm.vim), loaded after it:
"  - %exitmacro (leaves a %macro, like %exitrep for %rep) was shown as an unknown directive
"  - the text after %error / %warning / %fatal is a message (a string), not code: 'not', 'is'... were coloured as operators
if exists('b:current_syntax') && b:current_syntax !=# 'nasm' | finish | endif

syn match nasmPreProc "^\s*%exitmacro\>"

syn match nasmUserMessage "\(^\s*%\(error\|warning\|fatal\)\>\)\@<=[^;]*" contains=nasmMacroParam

hi def link nasmUserMessage String

" %macro name 2-3 / 1-* / 1+: the number of arguments, the '-' is not a subtraction
syn match nasmMacroArgCount "\(^\s*%i\=macro\s\+\S\+\s\+\)\@<=\d\+\(-\(\d\+\|\*\)\|+\)\=" 
hi def link nasmMacroArgCount Number

" Macro arguments: %1 / %2 (and %0) in their own colour, also inside a name built with them (_enum_%1_value: the name
" keeps one colour, the argument another one; nasm.vim coloured the end of such a name as an error / label)
syn match nasmMacroName "\k\+\ze%\d" containedin=nasmMacroDef
syn match nasmMacroName "\(%\d\+\)\@<=\k\+" containedin=nasmMacroDef
syn match nasmMacroName "\(%\d\+\)\@<=\.\k\+" containedin=nasmMacroDef
syn match nasmMacroParam "%\d\+" containedin=nasmMacroDef,nasmMacroName
hi def link nasmMacroName Identifier
hi def link nasmMacroParam Special

" Prefixes rep / repe / repz / repne / repnz / lock in the colour of the instructions (nasm.vim only knew %rep: they were
" coloured as labels)
syn case ignore
syn keyword nasmInstructionPrefix rep repe repz repne repnz lock
syn case match
hi def link nasmInstructionPrefix Statement

" Names defined by the file and its includes (matching/asm.lua gives them as keywords after the first draw, again when they
" change): the calls of a %macro in the colour of the macros, the %define / %assign / equ names in the one of the constants
" (nasm.vim coloured them as labels)
hi def link nasmUserMacro Macro
hi def link nasmUserConstant Constant
lua local buf = vim.api.nvim_get_current_buf() vim.schedule(function() require('matching.asm').syntax_names(buf) end)
