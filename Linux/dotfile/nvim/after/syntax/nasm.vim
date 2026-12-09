" Additions to the NASM syntax of Neovim (syntax/nasm.vim), loaded after it:
"  - %exitmacro (leaves a %macro, like %exitrep for %rep) was shown as an unknown directive
"  - the text after %error / %warning / %fatal is a message (a string), not code: 'not', 'is'... were coloured as operators
if exists('b:current_syntax') && b:current_syntax !=# 'nasm' | finish | endif

syn match nasmPreProc "^\s*%exitmacro\>"

syn match nasmUserMessageParam contained "%\(\d\+\|%\k\+\)"
syn match nasmUserMessage "\(^\s*%\(error\|warning\|fatal\)\>\)\@<=[^;]*" contains=nasmUserMessageParam

hi def link nasmUserMessage String
hi def link nasmUserMessageParam nasmMacroParam

" %macro name 2-3 / 1-* / 1+: the number of arguments, the '-' is not a subtraction
syn match nasmMacroArgCount "\(^\s*%i\=macro\s\+\S\+\s\+\)\@<=\d\+\(-\(\d\+\|\*\)\|+\)\=" 
hi def link nasmMacroArgCount Number
