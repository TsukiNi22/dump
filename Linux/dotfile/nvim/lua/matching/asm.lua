-- Assembly x86-64 (NASM syntax, Linux, System V ABI): instructions, registers, system calls, directives and snippets
-- with their documentation (operands, where the result goes, flags, implicit registers, the AT&T form), for the
-- completion ([ins] [reg] [sys] [dir] [snip] [lbl]) and the help under the mouse / K
local M = {}

-- NASM only: the GAS files ('asm', AT&T syntax: 'movq $60, %rax') get the completion of their asm-lsp server
M.filetypes = { nasm = true }

local syscall_registers = { 'rdi', 'rsi', 'rdx', 'r10', 'r8', 'r9' }
local comment_column = 24 -- Column of the ';' in the generated snippets

--------------------------------------------------------------------------------
-- Instructions
--------------------------------------------------------------------------------
-- name, forms ('syntax ; effect'), desc, ops { { operand, text } }, res (where the result goes), imp (implicit
-- registers), flags, att (AT&T / GAS form), note, snip (snippet when the default one built from the operands is not right)
local instructions = {}
local function ins(entry) table.insert(instructions, entry) end

local reg_mem = 'register or memory'
local reg_mem_imm = 'register, memory or immediate (no memory if dst is memory)'
local arith_flags = 'OF SF ZF AF CF PF set from the result'

-- Data movement
ins({ name = 'mov', forms = { 'mov dst, src ; dst = src' }, desc = 'Copies src into dst.',
    ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } }, res = '`dst`', flags = 'unchanged', att = 'movq %src, %dst',
    note = 'No memory to memory move. A 32-bit destination zeroes the upper 32 bits (`mov eax, 1` → rax = 1), an 8 / 16-bit one keeps the rest. Size of a memory store with an immediate: `mov qword [rdi], 0`.' })
ins({ name = 'movzx', forms = { 'movzx dst, src ; dst = zero extended src' }, desc = 'Copies a byte / word into a bigger register, the upper bits set to 0 (unsigned widening).',
    ops = { { 'dst', '16 / 32 / 64-bit register' }, { 'src', '8 / 16-bit register or memory (`byte [rsi]`)' } }, res = '`dst`', flags = 'unchanged', att = 'movzbq (%rsi), %rax',
    note = '32 → 64 bits: a plain `mov r32, r/m32` already zeroes the upper half. Usual: `movzx eax, byte [rsi]` to read one char.' })
ins({ name = 'movsx', forms = { 'movsx dst, src ; dst = sign extended src' }, desc = 'Copies a byte / word into a bigger register, keeping the sign (signed widening).',
    ops = { { 'dst', '16 / 32 / 64-bit register' }, { 'src', '8 / 16-bit register or memory' } }, res = '`dst`', flags = 'unchanged', att = 'movsbq (%rsi), %rax',
    note = '32 → 64 bits signed: `movsxd`.' })
ins({ name = 'movsxd', forms = { 'movsxd dst64, src32 ; dst = sign extended src' }, desc = 'Widens a signed 32-bit value to 64 bits.',
    ops = { { 'dst64', '64-bit register' }, { 'src32', '32-bit register or memory' } }, res = '`dst64`', flags = 'unchanged', att = 'movslq %eax, %rax',
    note = 'For eax → rax: `cdqe` (shorter).' })
ins({ name = 'lea', forms = { 'lea dst, [base + index*scale + disp] ; dst = address' }, desc = 'Computes an address without reading memory (Load Effective Address).',
    ops = { { 'dst', 'register' }, { '[...]', 'address: base + index * 1/2/4/8 + displacement' } }, res = '`dst`', flags = 'unchanged', att = 'leaq 8(%rdi,%rsi,4), %rax',
    note = 'Also cheap arithmetic: `lea rax, [rdi + rsi*4 + 8]`. Address of a label, position independent (PIE): `lea rsi, [rel message]`.' })
ins({ name = 'xchg', forms = { 'xchg a, b ; a <-> b' }, desc = 'Swaps two operands.', ops = { { 'a', reg_mem }, { 'b', 'register (one of the two)' } },
    res = '`a` and `b`', flags = 'unchanged', att = 'xchgq %rax, %rbx', note = 'With a memory operand it is atomic (implicit lock, slow).' })
ins({ name = 'push', forms = { 'push src ; rsp -= 8, [rsp] = src' }, desc = 'Pushes a value on the stack.', ops = { { 'src', '64-bit register, memory or immediate (sign-extended imm32)' } },
    res = '`[rsp]`', imp = 'writes `rsp`', flags = 'unchanged', att = 'pushq %rbx',
    note = 'The stack must be 16-byte aligned before a `call`: count your pushes (each one moves rsp by 8).' })
ins({ name = 'pop', forms = { 'pop dst ; dst = [rsp], rsp += 8' }, desc = 'Pops the top of the stack into dst.', ops = { { 'dst', '64-bit register or memory' } },
    res = '`dst`', imp = 'writes `rsp`', flags = 'unchanged', att = 'popq %rbx', note = 'Pop in the reverse order of the pushes.' })
ins({ name = 'bswap', forms = { 'bswap reg ; reverses the byte order' }, desc = 'Reverses the bytes of a 32 / 64-bit register (endianness: htonl).',
    ops = { { 'reg', '32 / 64-bit register' } }, res = '`reg`', flags = 'unchanged', att = 'bswapq %rax' })

-- Arithmetic
ins({ name = 'add', forms = { 'add dst, src ; dst = dst + src' }, desc = 'Addition.', ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } },
    res = '`dst`', flags = arith_flags .. ' (CF = unsigned carry, OF = signed overflow)', att = 'addq %src, %dst' })
ins({ name = 'sub', forms = { 'sub dst, src ; dst = dst - src' }, desc = 'Subtraction.', ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } },
    res = '`dst`', flags = arith_flags .. ' (CF = unsigned borrow)', att = 'subq %src, %dst', note = 'Reserve stack space: `sub rsp, 32`.' })
ins({ name = 'adc', forms = { 'adc dst, src ; dst = dst + src + CF' }, desc = 'Addition with the carry of the previous one (big numbers).',
    ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } }, res = '`dst`', imp = 'reads CF', flags = arith_flags, att = 'adcq %src, %dst' })
ins({ name = 'sbb', forms = { 'sbb dst, src ; dst = dst - (src + CF)' }, desc = 'Subtraction with the borrow of the previous one.',
    ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } }, res = '`dst`', imp = 'reads CF', flags = arith_flags, att = 'sbbq %src, %dst',
    note = '`sbb eax, eax` → eax = -1 if CF else 0 (branchless mask).' })
ins({ name = 'inc', forms = { 'inc dst ; dst = dst + 1' }, desc = 'Adds 1.', ops = { { 'dst', reg_mem } }, res = '`dst`',
    flags = 'OF SF ZF AF PF set, CF unchanged', att = 'incq %rax', note = 'Memory: give the size, `inc qword [counter]`.' })
ins({ name = 'dec', forms = { 'dec dst ; dst = dst - 1' }, desc = 'Subtracts 1.', ops = { { 'dst', reg_mem } }, res = '`dst`',
    flags = 'OF SF ZF AF PF set, CF unchanged', att = 'decq %rcx', note = 'Loop: `dec rcx` then `jnz .loop`.' })
ins({ name = 'neg', forms = { 'neg dst ; dst = -dst' }, desc = 'Two\'s complement negation.', ops = { { 'dst', reg_mem } }, res = '`dst`',
    flags = arith_flags .. ', CF = 1 unless dst was 0', att = 'negq %rax' })
ins({ name = 'mul', forms = { 'mul src ; rdx:rax = rax * src (64-bit)', 'mul src32 ; edx:eax = eax * src', 'mul src8 ; ax = al * src' },
    desc = 'Unsigned multiplication of rax by src.', ops = { { 'src', 'register or memory (no immediate: use `imul dst, src, imm`)' } },
    res = '`rdx:rax`: low half in `rax`, high half in `rdx`', imp = 'reads `rax`, writes `rax` and `rdx`',
    flags = 'CF = OF = 1 when the high half (rdx) is not 0, SF ZF AF PF undefined', att = 'mulq %rbx',
    note = 'rdx is always overwritten, even when the result fits in rax: save it if it holds a value (3rd argument!).' })
ins({ name = 'imul', forms = { 'imul src ; rdx:rax = rax * src (signed)', 'imul dst, src ; dst = dst * src', 'imul dst, src, imm ; dst = src * imm' },
    desc = 'Signed multiplication (the 2 / 3 operand forms keep the low half only: fine for signed and unsigned).',
    ops = { { 'dst', 'register' }, { 'src', reg_mem }, { 'imm', 'immediate (3 operand form)' } },
    res = '`rdx:rax` (1 operand) or `dst` (2 / 3 operands)', imp = '1 operand form: reads `rax`, writes `rax` and `rdx`',
    flags = 'CF = OF = 1 when the result was truncated, SF ZF AF PF undefined', att = 'imulq %rbx, %rax',
    snip = 'imul ${1:dst}, ${2:src}', note = 'Usual form: `imul rax, rbx` or `imul rax, rbx, 10` (does not touch rdx).' })
ins({ name = 'div', forms = { 'div src ; rax = rdx:rax / src, rdx = rdx:rax % src' },
    desc = 'Unsigned division of the 128-bit rdx:rax by src.', ops = { { 'src', 'register or memory (no immediate)' } },
    res = 'quotient in `rax`, remainder in `rdx` (32-bit: eax / edx, 8-bit: al / ah)', imp = 'reads `rdx:rax`, writes `rax` and `rdx`', flags = 'undefined',
    att = 'divq %rbx', note = 'Zero rdx first (`xor edx, edx`): an old value in rdx changes the dividend and a too big quotient crashes (#DE). Division by 0 → SIGFPE.' })
ins({ name = 'idiv', forms = { 'idiv src ; rax = rdx:rax / src, rdx = rdx:rax % src (signed)' },
    desc = 'Signed division of rdx:rax by src (the quotient is rounded toward 0, the remainder has the sign of the dividend).',
    ops = { { 'src', 'register or memory (no immediate)' } }, res = 'quotient in `rax`, remainder in `rdx`', imp = 'reads `rdx:rax`, writes `rax` and `rdx`',
    flags = 'undefined', att = 'idivq %rbx', note = 'Sign-extend rax into rdx first: `cqo` (64-bit) / `cdq` (32-bit). Division by 0 → SIGFPE.' })
ins({ name = 'cqo', forms = { 'cqo ; rdx:rax = sign extended rax' }, desc = 'Fills rdx with the sign of rax, before `idiv`.', res = '`rdx`', imp = 'reads `rax`', flags = 'unchanged', att = 'cqto' })
ins({ name = 'cdq', forms = { 'cdq ; edx:eax = sign extended eax' }, desc = 'Fills edx with the sign of eax, before a 32-bit `idiv`.', res = '`edx`', imp = 'reads `eax`', flags = 'unchanged', att = 'cltd' })
ins({ name = 'cdqe', forms = { 'cdqe ; rax = sign extended eax' }, desc = 'Widens the signed eax to rax.', res = '`rax`', imp = 'reads `eax`', flags = 'unchanged', att = 'cltq' })
ins({ name = 'cmp', forms = { 'cmp a, b ; flags = a - b (nothing stored)' }, desc = 'Compares two values: a subtraction that only sets the flags.',
    ops = { { 'a', reg_mem }, { 'b', reg_mem_imm } }, res = 'the flags only', flags = arith_flags, att = 'cmpq %b, %a (reversed!)',
    note = 'Then `jcc` / `setcc` / `cmovcc`. Signed: `jl jle jg jge`, unsigned: `jb jbe ja jae`.' })

-- Logic, shifts, bits
ins({ name = 'test', forms = { 'test a, b ; flags = a & b (nothing stored)' }, desc = 'Bitwise AND that only sets the flags.',
    ops = { { 'a', reg_mem }, { 'b', 'register or immediate' } }, res = 'the flags only', flags = 'SF ZF PF set, CF = OF = 0', att = 'testq %rax, %rax',
    note = '`test rax, rax` then `jz` / `js`: is it 0 / negative (shorter than `cmp rax, 0`).' })
ins({ name = 'and', forms = { 'and dst, src ; dst = dst & src' }, desc = 'Bitwise AND.', ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } }, res = '`dst`',
    flags = 'SF ZF PF set, CF = OF = 0', att = 'andq %src, %dst', note = 'Align the stack: `and rsp, -16`.' })
ins({ name = 'or', forms = { 'or dst, src ; dst = dst | src' }, desc = 'Bitwise OR.', ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } }, res = '`dst`',
    flags = 'SF ZF PF set, CF = OF = 0', att = 'orq %src, %dst' })
ins({ name = 'xor', forms = { 'xor dst, src ; dst = dst ^ src' }, desc = 'Bitwise exclusive OR.', ops = { { 'dst', reg_mem }, { 'src', reg_mem_imm } }, res = '`dst`',
    flags = 'SF ZF PF set, CF = OF = 0', att = 'xorq %src, %dst', note = '`xor eax, eax`: the usual way to set a register to 0 (short, zeroes all of rax).' })
ins({ name = 'not', forms = { 'not dst ; dst = ~dst' }, desc = 'Bitwise NOT (one\'s complement).', ops = { { 'dst', reg_mem } }, res = '`dst`', flags = 'unchanged', att = 'notq %rax' })
local shift_ops = { { 'dst', reg_mem }, { 'count', 'immediate or `cl` (only cl, masked to 0-63)' } }
ins({ name = 'shl', forms = { 'shl dst, count ; dst = dst << count' }, desc = 'Shift left (multiplies by 2^count).', ops = shift_ops, res = '`dst`',
    flags = 'CF = last bit shifted out, SF ZF PF set, OF defined for count 1', att = 'shlq $3, %rax', note = 'Same instruction as `sal`.' })
ins({ name = 'sal', forms = { 'sal dst, count ; dst = dst << count' }, desc = 'Arithmetic shift left (same as `shl`).', ops = shift_ops, res = '`dst`',
    flags = 'CF = last bit shifted out', att = 'salq $3, %rax' })
ins({ name = 'shr', forms = { 'shr dst, count ; dst = dst >> count (unsigned)' }, desc = 'Logical shift right: zeros come in (unsigned division by 2^count).', ops = shift_ops, res = '`dst`',
    flags = 'CF = last bit shifted out, SF ZF PF set', att = 'shrq $1, %rax' })
ins({ name = 'sar', forms = { 'sar dst, count ; dst = dst >> count (signed)' }, desc = 'Arithmetic shift right: copies of the sign bit come in (signed division by 2^count, rounded toward -infinity).',
    ops = shift_ops, res = '`dst`', flags = 'CF = last bit shifted out, SF ZF PF set', att = 'sarq $1, %rax' })
ins({ name = 'rol', forms = { 'rol dst, count ; rotate left' }, desc = 'Rotation left: the bits leaving on the left come back on the right.', ops = shift_ops, res = '`dst`', flags = 'CF = last bit rotated', att = 'rolq $8, %rax' })
ins({ name = 'ror', forms = { 'ror dst, count ; rotate right' }, desc = 'Rotation right.', ops = shift_ops, res = '`dst`', flags = 'CF = last bit rotated', att = 'rorq $8, %rax' })
ins({ name = 'bt', forms = { 'bt src, n ; CF = bit n of src' }, desc = 'Tests one bit.', ops = { { 'src', reg_mem }, { 'n', 'register or immediate' } }, res = '`CF`', flags = 'CF = the bit', att = 'btq $3, %rax',
    note = 'Then `jc` / `jnc`. `bts` / `btr` / `btc` also set / clear / flip the bit.' })
ins({ name = 'bsf', forms = { 'bsf dst, src ; dst = index of the lowest set bit' }, desc = 'Bit scan forward.', ops = { { 'dst', 'register' }, { 'src', reg_mem } }, res = '`dst`',
    flags = 'ZF = 1 when src is 0 (dst then undefined)', att = 'bsfq %rbx, %rax', note = '`tzcnt` gives 64 for 0 instead.' })
ins({ name = 'bsr', forms = { 'bsr dst, src ; dst = index of the highest set bit' }, desc = 'Bit scan reverse (log2 of src).', ops = { { 'dst', 'register' }, { 'src', reg_mem } }, res = '`dst`',
    flags = 'ZF = 1 when src is 0', att = 'bsrq %rbx, %rax', note = '`lzcnt` counts the leading zeros.' })
ins({ name = 'popcnt', forms = { 'popcnt dst, src ; dst = number of set bits' }, desc = 'Counts the bits set to 1.', ops = { { 'dst', 'register' }, { 'src', reg_mem } }, res = '`dst`',
    flags = 'ZF = (src == 0), others 0', att = 'popcntq %rbx, %rax' })
ins({ name = 'tzcnt', forms = { 'tzcnt dst, src ; dst = trailing zeros' }, desc = 'Counts the zeros below the lowest set bit (64 for 0).', ops = { { 'dst', 'register' }, { 'src', reg_mem } }, res = '`dst`', flags = 'CF = (src == 0), ZF = (dst == 0)', att = 'tzcntq %rbx, %rax' })
ins({ name = 'lzcnt', forms = { 'lzcnt dst, src ; dst = leading zeros' }, desc = 'Counts the zeros above the highest set bit (64 for 0).', ops = { { 'dst', 'register' }, { 'src', reg_mem } }, res = '`dst`', flags = 'CF = (src == 0), ZF = (dst == 0)', att = 'lzcntq %rbx, %rax' })

-- Control flow
ins({ name = 'jmp', forms = { 'jmp label ; rip = label', 'jmp reg / [mem] ; indirect jump' }, desc = 'Unconditional jump.', ops = { { 'label', 'label, register or memory' } },
    res = '`rip`', flags = 'unchanged', att = 'jmp label / jmp *%rax', snip = 'jmp ${1:label}' })
ins({ name = 'call', forms = { 'call function ; push return address, jmp function' }, desc = 'Calls a function: pushes the address of the next instruction then jumps.',
    ops = { { 'function', 'label, register or memory' } }, res = 'return value in `rax` (`rdx:rax` for 128 bits, `xmm0` for a float)', imp = 'writes `rsp` (-8)',
    flags = 'whatever the function leaves', att = 'call function / call *%rax',
    note = 'System V: arguments in `rdi rsi rdx rcx r8 r9` (floats `xmm0-7`), then on the stack. rsp must be 16-byte aligned *before* the call. The callee may destroy `rax rcx rdx rsi rdi r8-r11 xmm*`, it keeps `rbx rbp r12-r15`. Variadic (printf): `al` = number of vector registers used (`xor eax, eax`). libc in a PIE: `call printf wrt ..plt`.' })
ins({ name = 'ret', forms = { 'ret ; rip = [rsp], rsp += 8' }, desc = 'Returns to the caller (pops the return address).', imp = 'reads and writes `rsp`', flags = 'unchanged', att = 'ret',
    note = 'rsp must point to the return address again: undo the pushes / `sub rsp` first (`leave`). Return value in `rax`.' })
ins({ name = 'loop', forms = { 'loop label ; rcx -= 1, jump if rcx != 0' }, desc = 'Counted loop on rcx.', ops = { { 'label', 'label (short jump)' } }, res = '`rcx`, `rip`',
    imp = 'reads and writes `rcx`', flags = 'unchanged', att = 'loop label', note = 'Slower than `dec rcx` + `jnz label` on recent CPUs.' })
ins({ name = 'syscall', forms = { 'syscall ; rax = kernel function rax(rdi, rsi, rdx, r10, r8, r9)' }, desc = 'Calls the kernel (Linux x86-64).',
    res = '`rax`: the result, or `-errno` on error (rax in -4095 to -1)', imp = 'reads `rax` (number) and `rdi rsi rdx r10 r8 r9` (arguments), destroys `rcx` (return rip) and `r11` (rflags)',
    flags = 'unchanged for the program (restored from r11)', att = 'syscall',
    note = '4th argument in **r10**, not rcx. All the other registers are kept. Usual errors: -1 EPERM, -2 ENOENT, -9 EBADF, -11 EAGAIN, -12 ENOMEM, -13 EACCES, -14 EFAULT, -17 EEXIST, -22 EINVAL. Type `sys_` for the calls with their arguments.' })
ins({ name = 'int', forms = { 'int n ; software interrupt n' }, desc = 'Software interrupt. `int 0x80` = the old 32-bit system calls.', ops = { { 'n', 'immediate byte' } },
    flags = 'IF TF cleared during the handler', att = 'int $0x80',
    note = '`int 0x80` uses the 32-bit numbers (eax) and registers (ebx ecx edx esi edi ebp) and truncates the pointers to 32 bits: use `syscall` in 64-bit code. `int3` = breakpoint.' })
ins({ name = 'int3', forms = { 'int3 ; breakpoint' }, desc = 'Breakpoint trap (SIGTRAP), stops in gdb.', flags = 'unchanged', att = 'int3' })
ins({ name = 'leave', forms = { 'leave ; mov rsp, rbp + pop rbp' }, desc = 'Undoes the stack frame made by the prologue (before `ret`).', res = '`rsp`, `rbp`', imp = 'reads `rbp`', flags = 'unchanged', att = 'leave' })
ins({ name = 'enter', forms = { 'enter size, 0 ; push rbp, mov rbp, rsp, sub rsp, size' }, desc = 'Makes a stack frame of size bytes of locals.',
    ops = { { 'size', 'bytes of locals (multiple of 16)' }, { '0', 'nesting level, always 0 in C-like code' } }, res = '`rsp`, `rbp`', flags = 'unchanged', att = 'enter $16, $0',
    snip = 'enter ${1:16}, 0', note = 'Much slower than the 3 instructions it replaces: compilers never use it.' })
ins({ name = 'nop', forms = { 'nop ; nothing' }, desc = 'Does nothing (padding, alignment).', flags = 'unchanged', att = 'nop' })
ins({ name = 'hlt', forms = { 'hlt ; halts the CPU' }, desc = 'Halts until the next interrupt. Kernel mode only: in a program it crashes (SIGSEGV).', flags = 'unchanged', att = 'hlt' })
ins({ name = 'ud2', forms = { 'ud2 ; invalid instruction' }, desc = 'Raises an invalid opcode (SIGILL): marks a place that must never be reached.', flags = 'unchanged', att = 'ud2' })
ins({ name = 'cpuid', forms = { 'cpuid ; eax ebx ecx edx = CPU information for leaf eax' }, desc = 'CPU identification (vendor, features).', res = '`eax ebx ecx edx`', imp = 'reads `eax` (leaf) and `ecx` (sub-leaf)', flags = 'unchanged', att = 'cpuid' })
ins({ name = 'rdtsc', forms = { 'rdtsc ; edx:eax = time stamp counter' }, desc = 'Reads the cycle counter of the CPU (benchmarks).', res = '`edx:eax` (high:low, upper halves of rax / rdx zeroed)', flags = 'unchanged', att = 'rdtsc',
    note = 'Full value: `shl rdx, 32` then `or rax, rdx`.' })

-- Strings (rsi = source, rdi = destination, rcx = count with rep, DF = direction)
local string_note = 'Moves forward when DF = 0 (`cld`, the ABI default). b / w / d / q = 1 / 2 / 4 / 8 bytes.'
ins({ name = 'movsb', forms = { 'movsb ; [rdi] = [rsi], rsi += 1, rdi += 1', 'rep movsb ; memcpy(rdi, rsi, rcx)' }, desc = 'Copies bytes from [rsi] to [rdi].',
    res = '`[rdi]`', imp = 'reads and advances `rsi`, `rdi` (and decrements `rcx` with `rep`)', flags = 'unchanged', att = 'rep movsb', note = string_note })
ins({ name = 'movsq', forms = { 'movsq ; [rdi] = [rsi] (8 bytes), rsi += 8, rdi += 8', 'rep movsq ; copies rcx qwords' }, desc = 'Copies qwords from [rsi] to [rdi].',
    res = '`[rdi]`', imp = '`rsi`, `rdi`, `rcx` with rep', flags = 'unchanged', att = 'rep movsq', note = string_note })
ins({ name = 'stosb', forms = { 'stosb ; [rdi] = al, rdi += 1', 'rep stosb ; memset(rdi, al, rcx)' }, desc = 'Stores al at [rdi].',
    res = '`[rdi]`', imp = 'reads `al`, advances `rdi` (`rcx` with rep)', flags = 'unchanged', att = 'rep stosb', note = string_note })
ins({ name = 'stosq', forms = { 'stosq ; [rdi] = rax, rdi += 8', 'rep stosq ; fills rcx qwords with rax' }, desc = 'Stores rax at [rdi].',
    res = '`[rdi]`', imp = 'reads `rax`, advances `rdi` (`rcx` with rep)', flags = 'unchanged', att = 'rep stosq', note = string_note })
ins({ name = 'lodsb', forms = { 'lodsb ; al = [rsi], rsi += 1' }, desc = 'Loads the byte at [rsi] into al.', res = '`al`', imp = 'advances `rsi`', flags = 'unchanged', att = 'lodsb', note = string_note })
ins({ name = 'scasb', forms = { 'scasb ; compare al with [rdi], rdi += 1', 'repne scasb ; finds al (strlen / memchr)' }, desc = 'Compares al with the byte at [rdi].',
    res = 'the flags', imp = 'reads `al`, advances `rdi` (`rcx` with repne)', flags = 'like `cmp al, [rdi]`', att = 'repne scasb',
    note = 'strlen: `xor al, al` / `mov rcx, -1` / `repne scasb` / `not rcx` / `dec rcx` → length in rcx. ' .. string_note })
ins({ name = 'cmpsb', forms = { 'cmpsb ; compare [rsi] with [rdi], both += 1', 'repe cmpsb ; memcmp on rcx bytes' }, desc = 'Compares the bytes at [rsi] and [rdi].',
    res = 'the flags', imp = 'advances `rsi`, `rdi` (`rcx` with repe)', flags = 'like `cmp [rsi], [rdi]`', att = 'repe cmpsb', note = string_note })
ins({ name = 'rep', forms = { 'rep movsb / stosb ; repeats rcx times' }, desc = 'Prefix: repeats the string instruction while rcx != 0 (rcx decremented each time).', imp = 'reads and writes `rcx`', flags = 'unchanged',
    snip = 'rep ${1:movsb}', note = '`repe` / `repne`: also stop when the comparison is not equal / is equal (with cmps / scas).' })
ins({ name = 'lock', forms = { 'lock add [mem], src ; atomic read-modify-write' }, desc = 'Prefix: makes the memory operation atomic (threads).', flags = 'those of the instruction',
    snip = 'lock ${1:add} ${2:qword [mem]}, ${3:1}', note = 'Works with add sub inc dec and or xor xadd cmpxchg bts... `xchg` with memory is always locked.' })
ins({ name = 'xadd', forms = { 'xadd dst, src ; tmp = dst + src, src = dst, dst = tmp' }, desc = 'Exchange and add (atomic fetch_add with `lock`).',
    ops = { { 'dst', reg_mem }, { 'src', 'register' } }, res = '`dst` (sum) and `src` (old dst)', flags = arith_flags, att = 'lock xaddq %rax, (%rdi)' })
ins({ name = 'cmpxchg', forms = { 'cmpxchg dst, src ; if rax == dst: dst = src else rax = dst' }, desc = 'Compare and swap (atomic with `lock`).',
    ops = { { 'dst', reg_mem }, { 'src', 'register' } }, res = '`dst` or `rax`, ZF = 1 when the swap happened', imp = 'reads and writes `rax`', flags = 'like `cmp rax, dst`', att = 'lock cmpxchgq %rbx, (%rdi)' })
ins({ name = 'cld', forms = { 'cld ; DF = 0' }, desc = 'Clears the direction flag: the string instructions move forward.', flags = 'DF = 0', att = 'cld' })
ins({ name = 'std', forms = { 'std ; DF = 1' }, desc = 'Sets the direction flag: the string instructions move backward (restore with `cld`).', flags = 'DF = 1', att = 'std' })
ins({ name = 'clc', forms = { 'clc ; CF = 0' }, desc = 'Clears the carry flag.', flags = 'CF = 0', att = 'clc' })
ins({ name = 'stc', forms = { 'stc ; CF = 1' }, desc = 'Sets the carry flag.', flags = 'CF = 1', att = 'stc' })

-- The other sizes of the string instructions (b above, movsq / stosq above, movsd: the SSE entry has its string form)
local function string_ins(name, forms, desc, res, imp, flags, att)
    ins({ name = name, forms = forms, desc = desc, res = res, imp = imp, flags = flags, att = att, note = string_note })
end
for _, size in ipairs({ { 'w', 2, 'ax', 'words', 'w' }, { 'd', 4, 'eax', 'dwords', 'l' }, { 'q', 8, 'rax', 'qwords', 'q' } }) do
    local s, bytes, acc, unit, gas = unpack(size)
    local plus, one = ' += ' .. bytes, unit:sub(1, -2)
    if s == 'w' then
        string_ins('movsw', { 'movsw ; [rdi] = [rsi] (2 bytes), rsi += 2, rdi += 2', 'rep movsw ; copies rcx words' }, 'Copies words from [rsi] to [rdi].',
            '`[rdi]`', '`rsi`, `rdi`, `rcx` with rep', 'unchanged', 'rep movsw')
    end
    if s ~= 'q' then
        string_ins('stos' .. s, { 'stos' .. s .. ' ; [rdi] = ' .. acc .. ', rdi' .. plus, 'rep stos' .. s .. ' ; fills rcx ' .. unit .. ' with ' .. acc },
            'Stores ' .. acc .. ' at [rdi].', '`[rdi]`', 'reads `' .. acc .. '`, advances `rdi` (`rcx` with rep)', 'unchanged', 'rep stos' .. gas)
    end
    string_ins('lods' .. s, { 'lods' .. s .. ' ; ' .. acc .. ' = [rsi], rsi' .. plus }, 'Loads the ' .. one .. ' at [rsi] into ' .. acc .. '.',
        '`' .. acc .. '`', 'advances `rsi`', 'unchanged', 'lods' .. gas)
    string_ins('scas' .. s, { 'scas' .. s .. ' ; compare ' .. acc .. ' with [rdi], rdi' .. plus, 'repne scas' .. s .. ' ; finds ' .. acc .. ' in rcx ' .. unit },
        'Compares ' .. acc .. ' with the ' .. one .. ' at [rdi].', 'the flags', 'reads `' .. acc .. '`, advances `rdi` (`rcx` with repne / repe)',
        'like `cmp ' .. acc .. ', [rdi]`', 'repne scas' .. gas)
    if s ~= 'd' then
        string_ins('cmps' .. s, { 'cmps' .. s .. ' ; compare [rsi] with [rdi], both' .. plus, 'repe cmps' .. s .. ' ; compares rcx ' .. unit },
            'Compares the ' .. unit .. ' at [rsi] and [rdi].', 'the flags', 'advances `rsi`, `rdi` (`rcx` with repe / repne)', 'like `cmp [rsi], [rdi]`', 'repe cmps' .. gas)
    end
end
ins({ name = 'cmpsd', forms = { 'cmpsd ; compare the dwords at [rsi] and [rdi], both += 4 (string, no operands)', 'cmpsd xmm, src, pred ; double compare (SSE): low lane = all 1s when true' },
    desc = 'Compares the dwords at [rsi] and [rdi] (string form), or two doubles with a predicate (SSE form: 0 eq, 1 lt, 2 le, 3 unord, 4 neq, 5 nlt, 6 nle, 7 ord).',
    res = 'the flags (string), `xmm` (SSE)', imp = 'string: advances `rsi`, `rdi` (`rcx` with repe / repne)', flags = 'string: like `cmp [rsi], [rdi]`, SSE: unchanged',
    att = 'repe cmpsl', note = string_note })
for _, prefix in ipairs({
    { 'repe', 'repz', 'equal', 'ZF = 1', 'cmpsb', 'compares two blocks', 'ZF = 0 → a difference was found (rsi / rdi one past it)' },
    { 'repne', 'repnz', 'not equal', 'ZF = 0', 'scasb', 'looks for a value', 'ZF = 1 → found (rdi one past it)' },
}) do
    for index, name in ipairs({ prefix[1], prefix[2] }) do
        local alias = index > 1 and (' Same as `' .. prefix[1] .. '`.') or ''
        ins({ name = name, forms = { name .. ' ' .. prefix[5] .. ' ; repeats while rcx != 0 and ' .. prefix[3] .. ' (' .. prefix[4] .. ')' },
            desc = 'Prefix: repeats cmps / scas while rcx != 0 and the values are ' .. prefix[3] .. ' (' .. prefix[4] .. '): ' .. prefix[6] .. '.' .. alias,
            imp = 'reads and writes `rcx`, reads ZF', flags = 'those of the last comparison', snip = name .. ' ${1:' .. prefix[5] .. '}',
            note = 'After it: ' .. prefix[7] .. ', rcx = what was left. Set rcx (the count) and `cld` first.' })
    end
end

-- Sign extensions of the small sizes (cdq / cqo / cdqe above), flags
ins({ name = 'cbw', forms = { 'cbw ; ax = sign extended al' }, desc = 'Sign-extends al into ax.', res = '`ax`', imp = 'reads `al`', flags = 'unchanged', att = 'cbtw' })
ins({ name = 'cwde', forms = { 'cwde ; eax = sign extended ax' }, desc = 'Sign-extends ax into eax (the upper half of rax set to 0).', res = '`eax`', imp = 'reads `ax`', flags = 'unchanged', att = 'cwtl' })
ins({ name = 'cwd', forms = { 'cwd ; dx:ax = sign extended ax' }, desc = 'Sign-extends ax into dx:ax (before an `idiv` of words).', res = '`dx`', imp = 'reads `ax`', flags = 'unchanged', att = 'cwtd' })
ins({ name = 'pushfq', forms = { 'pushfq ; push rflags' }, desc = 'Pushes the flags register (rflags).', imp = '`rsp` -= 8', flags = 'unchanged', att = 'pushfq',
    note = '`pushf` is the same in 64-bit mode. Counts as a push for the stack alignment, restored by `popfq`.' })
ins({ name = 'popfq', forms = { 'popfq ; rflags = pop' }, desc = 'Pops the flags register (rflags).', imp = '`rsp` += 8', flags = 'all, from the stack', att = 'popfq',
    note = '`popf` is the same in 64-bit mode.' })
ins({ name = 'lahf', forms = { 'lahf ; ah = SF ZF AF PF CF' }, desc = 'Copies the low flags into ah.', res = '`ah`', flags = 'unchanged', att = 'lahf' })
ins({ name = 'sahf', forms = { 'sahf ; SF ZF AF PF CF = ah' }, desc = 'Sets the low flags from ah.', imp = 'reads `ah`', flags = 'SF ZF AF PF CF from ah', att = 'sahf' })
ins({ name = 'cmc', forms = { 'cmc ; CF = !CF' }, desc = 'Inverts the carry flag.', flags = 'CF inverted', att = 'cmc' })

-- Bits
for _, bit in ipairs({ { 'bts', 'sets it (1)' }, { 'btr', 'clears it (0)' }, { 'btc', 'inverts it' } }) do
    ins({ name = bit[1], forms = { bit[1] .. ' dst, bit ; CF = bit of dst, then ' .. bit[2] }, desc = 'Tests a bit of dst (into CF) and ' .. bit[2] .. '.',
        ops = { { 'dst', reg_mem }, { 'bit', 'register or immediate (index of the bit)' } }, res = '`dst`, CF = the old bit', flags = 'CF = the old bit (OF SF AF PF undefined)',
        att = bit[1] .. 'q $3, %rax', note = 'Atomic with `lock` on memory (flags shared by threads).' })
end
for _, shift in ipairs({ { 'shld', 'left', 'top' }, { 'shrd', 'right', 'bottom' } }) do
    ins({ name = shift[1], forms = { shift[1] .. ' dst, src, count ; dst shifted ' .. shift[2] .. ', the bits shifted in come from src' },
        desc = 'Double precision shift ' .. shift[2] .. ': the bits that enter dst come from the ' .. shift[3] .. ' of src (src unchanged).',
        ops = { { 'dst', reg_mem }, { 'src', 'register (same size)' }, { 'count', 'immediate or `cl`' } }, res = '`dst`',
        flags = 'CF = last bit shifted out, SF ZF PF from the result (OF for a count of 1)', att = shift[1] .. 'q $4, %rbx, %rax',
        note = 'Shifts a 128-bit value held in two registers.' })
end

-- Loops and jumps on rcx
for _, loop in ipairs({ { 'loope', 'ZF = 1', 'equal', 'loopz' }, { 'loopne', 'ZF = 0', 'not equal', 'loopnz' } }) do
    ins({ name = loop[1], forms = { loop[1] .. ' label ; rcx -= 1, jump if rcx != 0 and ' .. loop[2] },
        desc = 'Decrements rcx and jumps while rcx != 0 and ' .. loop[3] .. ' (' .. loop[2] .. ').', ops = { { 'label', 'label (short jump)' } }, res = '`rip`',
        imp = 'decrements `rcx`, reads ZF', flags = 'unchanged', att = loop[1] .. ' label', note = '`' .. loop[4] .. '` is the same. Short jump only (-128 to 127 bytes).' })
end
ins({ name = 'jrcxz', forms = { 'jrcxz label ; jump if rcx == 0' }, desc = 'Jumps when rcx is 0 (the flags are not read).', ops = { { 'label', 'label (short jump)' } }, res = '`rip`',
    imp = 'reads `rcx`', flags = 'unchanged', att = 'jrcxz label', note = 'Short jump only (-128 to 127 bytes), `jecxz` tests ecx. Skips a `loop` / `rep` with a count of 0.' })

-- Memory, CPU
ins({ name = 'xlatb', forms = { 'xlatb ; al = [rbx + al]' }, desc = 'Table lookup: replaces al by the byte at rbx + al (al unsigned).', res = '`al`',
    imp = 'reads `rbx` (table) and `al` (index)', flags = 'unchanged', att = 'xlat' })
ins({ name = 'movbe', forms = { 'movbe dst, src ; dst = src with its bytes in reverse order' }, desc = 'Moves and swaps the byte order (big endian load / store).',
    ops = { { 'dst', 'register or memory' }, { 'src', 'register or memory (one of the two in memory)' } }, res = '`dst`', flags = 'unchanged', att = 'movbe (%rdi), %rax',
    note = 'One operand must be in memory (`bswap` for a register). Network order (big endian) of 16 / 32 / 64-bit values.' })
ins({ name = 'pause', forms = { 'pause ; hint of a spin-wait loop' }, desc = 'Hint in a spin-wait loop: less power, no memory order penalty when the loop ends.', flags = 'unchanged',
    att = 'pause', note = 'In the body of a loop waiting on a lock: `.wait: pause / cmp byte [lock], 0 / jne .wait`.' })
for _, fence in ipairs({
    { 'lfence', 'loads', 'Also waits for the previous instructions: `lfence / rdtsc` for a precise measure.' },
    { 'sfence', 'stores', 'Orders the non-temporal stores (`movnti`, `movntdq`).' },
    { 'mfence', 'loads and stores', 'Full barrier (a store then a load of another address stay in this order).' },
}) do
    ins({ name = fence[1], forms = { fence[1] .. ' ; the ' .. fence[2] .. ' before it are done first' },
        desc = 'Memory barrier: the ' .. fence[2] .. ' before it complete before the ' .. fence[2] .. ' after it.', flags = 'unchanged', att = fence[1], note = fence[3] })
end
ins({ name = 'rdtscp', forms = { 'rdtscp ; edx:eax = time stamp counter, ecx = processor id' }, desc = 'Reads the cycle counter once the previous instructions are done (end of a measure).',
    res = '`edx:eax` (high:low), `ecx` (id of the core)', flags = 'unchanged', att = 'rdtscp', note = 'Destroys rcx too. Full value: `shl rdx, 32` then `or rax, rdx`.' })
for _, random in ipairs({ { 'rdrand', 'random number' }, { 'rdseed', 'random seed (entropy source)' } }) do
    ins({ name = random[1], forms = { random[1] .. ' reg ; reg = ' .. random[2] .. ', CF = 1 when valid' }, desc = 'Hardware ' .. random[2] .. '.',
        ops = { { 'reg', '16 / 32 / 64-bit register' } }, res = '`reg`', flags = 'CF = 1 when valid (try again when 0), OF SF ZF AF PF = 0', att = random[1] .. ' %rax',
        note = 'Loop until CF = 1: `.retry: ' .. random[1] .. ' rax / jnc .retry`.' })
end
ins({ name = 'crc32', forms = { 'crc32 dst, src ; dst = CRC32-C of src, continued from dst' }, desc = 'Accumulates a CRC32-C (Castagnoli) over src (SSE4.2).',
    ops = { { 'dst', '32 / 64-bit register' }, { 'src', '8 / 16 / 32 / 64-bit register or memory' } }, res = '`dst`', flags = 'unchanged', att = 'crc32b (%rsi), %eax',
    note = 'Not the CRC32 of zlib (another polynomial). Start at -1 (`mov eax, -1`), end with `not eax`.' })
ins({ name = 'cmpxchg16b', forms = { 'cmpxchg16b [mem] ; if rdx:rax == [mem]: [mem] = rcx:rbx else rdx:rax = [mem]' }, desc = '128-bit compare and swap (atomic with `lock`).',
    ops = { { 'mem', 'oword memory, 16-byte aligned' } }, res = '`[mem]` or `rdx:rax`, ZF = 1 when the swap happened', imp = 'reads and writes `rdx:rax`, reads `rcx:rbx`',
    flags = 'ZF only', att = 'lock cmpxchg16b (%rdi)', snip = 'cmpxchg16b ${1:oword [mem]}', note = 'Lock-free stacks / lists (pointer + counter). rbx is callee-saved: push / pop it.' })
ins({ name = 'endbr64', forms = { 'endbr64 ; landing point of an indirect jmp / call' }, desc = 'Marks a valid target of an indirect branch (Intel CET, `-fcf-protection`).',
    flags = 'unchanged', att = 'endbr64', note = 'A `nop` on the CPUs without CET. At the entry of the functions called through a pointer when the program is built with IBT.' })

-- BMI1 / BMI2: 3 operands, the sources unchanged
local bmi_note = 'BMI1 / BMI2 (Intel Haswell, AMD Excavator and later): check `cpuid` first in a program that has to run everywhere.'
local bmi_ops = { { 'dst', '32 / 64-bit register' }, { 'src', 'register or memory' } }
ins({ name = 'andn', forms = { 'andn dst, a, b ; dst = ~a & b' }, desc = 'And with the first source inverted.', ops = { { 'dst', '32 / 64-bit register' }, { 'a', 'register' }, { 'b', 'register or memory' } },
    res = '`dst`', flags = 'SF ZF from the result, OF CF = 0', att = 'andn %rbx, %rcx, %rax', note = bmi_note })
ins({ name = 'bzhi', forms = { 'bzhi dst, src, index ; dst = src with the bits from index up set to 0' }, desc = 'Keeps the low `index` bits of src (index = low byte of the register).',
    ops = { { 'dst', '32 / 64-bit register' }, { 'src', 'register or memory' }, { 'index', 'register' } }, res = '`dst`',
    flags = 'ZF SF from the result, CF = 1 when index >= the size, OF = 0', att = 'bzhi %rcx, %rbx, %rax', note = bmi_note })
for _, bits in ipairs({
    { 'pdep', 'the low bits of src put at the 1 bits of mask', 'Parallel bit deposit: scatters the low bits of src to the positions of the 1 bits of mask.' },
    { 'pext', 'the bits of src under the 1 bits of mask, packed low', 'Parallel bit extract: gathers the bits of src selected by mask into the low bits of dst.' },
}) do
    ins({ name = bits[1], forms = { bits[1] .. ' dst, src, mask ; ' .. bits[2] }, desc = bits[3],
        ops = { { 'dst', '32 / 64-bit register' }, { 'src', 'register' }, { 'mask', 'register or memory' } }, res = '`dst`', flags = 'unchanged',
        att = bits[1] .. ' %rcx, %rbx, %rax', note = bmi_note })
end
for _, shift in ipairs({ { 'shlx', 'dst = src << count' }, { 'shrx', 'dst = src >> count (unsigned)' }, { 'sarx', 'dst = src >> count (signed)' } }) do
    ins({ name = shift[1], forms = { shift[1] .. ' dst, src, count ; ' .. shift[2] }, desc = 'Shift by a register, the flags unchanged.',
        ops = { bmi_ops[1], bmi_ops[2], { 'count', 'register (any, masked to 5 / 6 bits)' } }, res = '`dst`', flags = 'unchanged',
        att = shift[1] .. ' %rcx, %rbx, %rax', note = bmi_note })
end
ins({ name = 'rorx', forms = { 'rorx dst, src, imm ; dst = src rotated right by imm' }, desc = 'Rotate right by an immediate, the flags unchanged.',
    ops = { bmi_ops[1], bmi_ops[2], { 'imm', 'immediate' } }, res = '`dst`', flags = 'unchanged', att = 'rorx $8, %rbx, %rax', note = bmi_note })
ins({ name = 'blsi', forms = { 'blsi dst, src ; dst = src & -src' }, desc = 'Keeps only the lowest 1 bit of src.', ops = bmi_ops, res = '`dst`',
    flags = 'ZF SF from the result, CF = 1 when src != 0, OF = 0', att = 'blsi %rbx, %rax', note = bmi_note })
ins({ name = 'blsr', forms = { 'blsr dst, src ; dst = src & (src - 1)' }, desc = 'Clears the lowest 1 bit of src (walks the bits set one by one).', ops = bmi_ops, res = '`dst`',
    flags = 'ZF SF from the result, CF = 1 when src == 0, OF = 0', att = 'blsr %rbx, %rax', note = bmi_note })

-- Floats (SSE2, scalar): ss = float (32-bit), sd = double (64-bit)
local float_note = 'Floats are passed and returned in `xmm0-7` (`xmm0` = return value), all caller-saved. ss = float, sd = double.'
local float_ops = { { 'dst', 'xmm register' }, { 'src', 'xmm register or memory' } }
for _, op in ipairs({ { 'add', '+', 'Addition' }, { 'sub', '-', 'Subtraction' }, { 'mul', '*', 'Multiplication' }, { 'div', '/', 'Division' } }) do
    for _, kind in ipairs({ { 'ss', 'float' }, { 'sd', 'double' } }) do
        ins({ name = op[1] .. kind[1], forms = { op[1] .. kind[1] .. ' dst, src ; dst = dst ' .. op[2] .. ' src (' .. kind[2] .. ')' },
            desc = op[3] .. ' of ' .. kind[2] .. 's.', ops = float_ops, res = '`dst` (low lane)', flags = 'unchanged', att = op[1] .. kind[1] .. ' %xmm1, %xmm0', note = float_note })
    end
end
ins({ name = 'movss', forms = { 'movss dst, src ; one float' }, desc = 'Moves a float (32-bit) between xmm registers and memory.', ops = float_ops, res = '`dst`', flags = 'unchanged', att = 'movss (%rdi), %xmm0', note = float_note })
ins({ name = 'movsd', forms = { 'movsd xmm, src ; one double (SSE)', 'movsd ; [rdi] = [rsi] 4 bytes (string, no operands)' }, desc = 'Moves a double between xmm registers and memory (with operands), or copies a dword (string form).',
    ops = float_ops, res = '`dst`', flags = 'unchanged', att = 'movsd (%rdi), %xmm0', note = float_note })
ins({ name = 'sqrtsd', forms = { 'sqrtsd dst, src ; dst = sqrt(src)' }, desc = 'Square root of a double.', ops = float_ops, res = '`dst`', flags = 'unchanged', att = 'sqrtsd %xmm1, %xmm0', note = float_note })
ins({ name = 'cvtsi2sd', forms = { 'cvtsi2sd xmm, int ; xmm = (double) int' }, desc = 'Integer → double.', ops = { { 'xmm', 'xmm register' }, { 'int', '32 / 64-bit register or memory' } }, res = '`xmm`', flags = 'unchanged', att = 'cvtsi2sdq %rax, %xmm0', snip = 'cvtsi2sd ${1:xmm0}, ${2:rax}' })
ins({ name = 'cvttsd2si', forms = { 'cvttsd2si reg, xmm ; reg = (long) xmm, truncated' }, desc = 'Double → integer, truncated toward 0 (like a C cast).', ops = { { 'reg', '32 / 64-bit register' }, { 'xmm', 'xmm register or memory' } }, res = '`reg`', flags = 'unchanged', att = 'cvttsd2si %xmm0, %rax', snip = 'cvttsd2si ${1:rax}, ${2:xmm0}' })
ins({ name = 'cvtss2sd', forms = { 'cvtss2sd dst, src ; float → double' }, desc = 'Float → double.', ops = float_ops, res = '`dst`', flags = 'unchanged', att = 'cvtss2sd %xmm1, %xmm0', note = 'printf takes doubles: convert the floats first.' })
ins({ name = 'ucomisd', forms = { 'ucomisd a, b ; compares two doubles' }, desc = 'Compares doubles and sets the flags like an unsigned compare.', ops = { { 'a', 'xmm register' }, { 'b', 'xmm register or memory' } }, res = 'the flags',
    flags = 'ZF PF CF (PF = 1: one of them is NaN)', att = 'ucomisd %xmm1, %xmm0', note = 'Then `ja jae jb jbe je` (the unsigned conditions), `jp` for NaN.' })
ins({ name = 'pxor', forms = { 'pxor xmm, xmm ; xmm = 0 when both are the same' }, desc = 'Bitwise XOR of xmm registers: `pxor xmm0, xmm0` sets 0.0.', ops = { { 'dst', 'xmm register' }, { 'src', 'xmm register or memory' } }, res = '`dst`', flags = 'unchanged', att = 'pxor %xmm0, %xmm0' })
ins({ name = 'movq', forms = { 'movq xmm, r64 ; bits of r64 into xmm', 'movq r64, xmm ; bits of xmm into r64' }, desc = 'Copies 64 bits between a general register and an xmm register (no conversion).',
    ops = { { 'dst', 'xmm or 64-bit register' }, { 'src', 'xmm or 64-bit register / memory' } }, res = '`dst`', flags = 'unchanged', att = 'movq %rax, %xmm0' })

-- Conditions: jcc, setcc, cmovcc
local conditions = {
    { 'e', 'equal / zero', 'ZF = 1', { 'z' } }, { 'ne', 'not equal / not zero', 'ZF = 0', { 'nz' } },
    { 'g', 'greater (signed >)', 'ZF = 0 and SF = OF', { 'nle' } }, { 'ge', 'greater or equal (signed >=)', 'SF = OF', { 'nl' } },
    { 'l', 'less (signed <)', 'SF != OF', { 'nge' } }, { 'le', 'less or equal (signed <=)', 'ZF = 1 or SF != OF', { 'ng' } },
    { 'a', 'above (unsigned >)', 'CF = 0 and ZF = 0', { 'nbe' } }, { 'ae', 'above or equal (unsigned >=)', 'CF = 0', { 'nb', 'nc' } },
    { 'b', 'below (unsigned <)', 'CF = 1', { 'nae', 'c' } }, { 'be', 'below or equal (unsigned <=)', 'CF = 1 or ZF = 1', { 'na' } },
    { 's', 'sign (negative)', 'SF = 1', {} }, { 'ns', 'not sign (positive or 0)', 'SF = 0', {} },
    { 'o', 'overflow (signed)', 'OF = 1', {} }, { 'no', 'no overflow', 'OF = 0', {} },
    { 'p', 'parity (NaN after ucomisd)', 'PF = 1', { 'pe' } }, { 'np', 'no parity', 'PF = 0', { 'po' } },
}
local condition_note = 'After `cmp a, b`: the condition is read as "a <cond> b". Signed: g ge l le, unsigned: a ae b be.'
for _, condition in ipairs(conditions) do
    for index, suffix in ipairs({ condition[1], unpack(condition[4]) }) do
        local alias = index > 1 and (' Same as the `' .. condition[1] .. '` form.') or ''
        ins({ name = 'j' .. suffix, forms = { 'j' .. suffix .. ' label ; jump if ' .. condition[2] }, desc = 'Jumps when ' .. condition[2] .. ' (' .. condition[3] .. ').' .. alias,
            ops = { { 'label', 'label' } }, res = '`rip`', imp = 'reads the flags: ' .. condition[3], flags = 'unchanged', att = 'j' .. suffix .. ' label', note = condition_note })
        ins({ name = 'set' .. suffix, forms = { 'set' .. suffix .. ' dst8 ; dst8 = 1 if ' .. condition[2] .. ' else 0' }, desc = 'Stores 1 when ' .. condition[2] .. ' (' .. condition[3] .. '), else 0.' .. alias,
            ops = { { 'dst8', '8-bit register or memory (`al`, `byte [x]`)' } }, res = '`dst8`', imp = 'reads the flags', flags = 'unchanged', att = 'set' .. suffix .. ' %al',
            note = 'A byte only: widen it with `movzx eax, al`. ' .. condition_note })
        ins({ name = 'cmov' .. suffix, forms = { 'cmov' .. suffix .. ' dst, src ; dst = src if ' .. condition[2] }, desc = 'Moves src into dst when ' .. condition[2] .. ' (' .. condition[3] .. '), branchless.' .. alias,
            ops = { { 'dst', '16 / 32 / 64-bit register' }, { 'src', 'register or memory (no immediate)' } }, res = '`dst`', imp = 'reads the flags', flags = 'unchanged',
            att = 'cmov' .. suffix .. 'q %rbx, %rax', note = 'A 32-bit dst is zero-extended even when nothing is moved. ' .. condition_note })
    end
end

--------------------------------------------------------------------------------
-- Registers
--------------------------------------------------------------------------------
-- { 64, 32, 16, low 8, high 8, role }
local register_list = {
    { 'rax', 'eax', 'ax', 'al', 'ah', 'Accumulator. **Return value** of the functions (`rdx:rax` for 128 bits), **number of the system call** before `syscall` and its result after, implicit operand of `mul` / `div`. Variadic calls: `al` = number of vector registers used. Caller-saved.' },
    { 'rbx', 'ebx', 'bx', 'bl', 'bh', 'General purpose. **Callee-saved**: a function that uses it must push / pop it.' },
    { 'rcx', 'ecx', 'cx', 'cl', 'ch', '**4th argument** of a function. Counter of `loop` and `rep`, `cl` = count of the shifts. **Destroyed by `syscall`** (return address). Caller-saved.' },
    { 'rdx', 'edx', 'dx', 'dl', 'dh', '**3rd argument** (functions and system calls). High half of `mul` / `div` (`rdx:rax`), 2nd return register. Caller-saved.' },
    { 'rsi', 'esi', 'si', 'sil', nil, '**2nd argument** (functions and system calls). Source of the string instructions (`movs`, `lods`, `cmps`). Caller-saved.' },
    { 'rdi', 'edi', 'di', 'dil', nil, '**1st argument** (functions and system calls). Destination of the string instructions (`movs`, `stos`, `scas`). Caller-saved.' },
    { 'rbp', 'ebp', 'bp', 'bpl', nil, '**Frame pointer**: base of the frame after `push rbp` / `mov rbp, rsp` (locals at `[rbp - 8]`..., stack arguments from `[rbp + 16]`). Callee-saved.' },
    { 'rsp', 'esp', 'sp', 'spl', nil, '**Stack pointer**: top of the stack, which grows down. Must be **16-byte aligned before each `call`** (at the entry of a function it is 8 off: the return address). Changed by push / pop / call / ret.' },
    { 'r8', 'r8d', 'r8w', 'r8b', nil, '**5th argument** (functions and system calls). Caller-saved.' },
    { 'r9', 'r9d', 'r9w', 'r9b', nil, '**6th argument** (functions and system calls). The next arguments go on the stack. Caller-saved.' },
    { 'r10', 'r10d', 'r10w', 'r10b', nil, '**4th argument of a system call** (rcx for a function: `syscall` destroys rcx). Caller-saved.' },
    { 'r11', 'r11d', 'r11w', 'r11b', nil, 'Scratch. **Destroyed by `syscall`** (holds rflags). Caller-saved.' },
    { 'r12', 'r12d', 'r12w', 'r12b', nil, 'General purpose. **Callee-saved** (kept across calls: good for values that must survive a `call`).' },
    { 'r13', 'r13d', 'r13w', 'r13b', nil, 'General purpose. **Callee-saved**.' },
    { 'r14', 'r14d', 'r14w', 'r14b', nil, 'General purpose. **Callee-saved**.' },
    { 'r15', 'r15d', 'r15w', 'r15b', nil, 'General purpose. **Callee-saved**.' },
}
local registers = {} -- name -> { name, size, doc }
local register_order = {}
local function add_register(name, size, doc)
    registers[name] = { name = name, size = size, doc = doc }
    table.insert(register_order, name)
end
for _, reg in ipairs(register_list) do
    add_register(reg[1], 64, reg[6])
    add_register(reg[2], 32, 'Low 32 bits of `' .. reg[1] .. '`. **Writing it zeroes the upper 32 bits** of ' .. reg[1] .. '.\n\n' .. reg[6])
    add_register(reg[3], 16, 'Low 16 bits of `' .. reg[1] .. '` (writing it keeps the other bits).\n\n' .. reg[6])
    add_register(reg[4], 8, 'Low byte of `' .. reg[1] .. '` (writing it keeps the other bits).\n\n' .. reg[6])
    if reg[5] then add_register(reg[5], 8, 'Bits 8-15 of `' .. reg[1] .. '` (not usable with r8-r15, sil, dil... in the same instruction).\n\n' .. reg[6]) end
end
local ordinals = { '1st', '2nd', '3rd', '4th', '5th', '6th', '7th', '8th' }
for index = 0, 15 do
    local role = index == 0 and '**1st float argument and float return value**.'
        or index < 8 and ('**' .. ordinals[index + 1] .. ' float argument**.') or 'Scratch.'
    add_register('xmm' .. index, 128, 'SSE register (128 bits: 1 double / float in the low lane for scalar code). ' .. role .. ' Caller-saved.')
end
add_register('rip', 64, 'Instruction pointer: address of the next instruction. Not writable directly (jmp / call / ret). `[rel label]` = address relative to rip (position independent code).')

--------------------------------------------------------------------------------
-- System calls (Linux x86-64): rax = number, arguments in rdi rsi rdx r10 r8 r9, result in rax (-errno on error)
--------------------------------------------------------------------------------
-- { name, number, C return type, description, { { type, name, meaning } }, returns, note }
local fd_arg = { 'unsigned int', 'fd', 'file descriptor (0 stdin, 1 stdout, 2 stderr)' }
local path_arg = { 'const char *', 'pathname', 'path, a string ending with 0' }
local mode_arg = { 'umode_t', 'mode', 'permissions in octal, `0o644` / `0o755` in NASM' }
local open_flags = 'flags: O_RDONLY 0, O_WRONLY 1, O_RDWR 2, O_CREAT 0o100, O_EXCL 0o200, O_TRUNC 0o1000, O_APPEND 0o2000, O_NONBLOCK 0o4000, O_DIRECTORY 0o200000, O_CLOEXEC 0o2000000 (OR them)'
local sockaddr_note = 'struct sockaddr_in (16 bytes): `dw 2` (AF_INET), `dw port` in big endian (`xchg al, ah` / `ror ax, 8`), `dd address` (big endian), `dq 0`.'
local syscalls = {
    { 'read', 0, 'ssize_t', 'Reads up to count bytes from a file descriptor.', { fd_arg, { 'char *', 'buf', 'where the bytes are written' }, { 'size_t', 'count', 'size of buf' } },
        'number of bytes read, **0 at the end of the file**', 'Can read less than count (terminal: one line, pipe: what is there).' },
    { 'write', 1, 'ssize_t', 'Writes count bytes to a file descriptor.', { fd_arg, { 'const char *', 'buf', 'address of the bytes' }, { 'size_t', 'count', 'number of bytes' } },
        'number of bytes written (can be less than count)', 'Length of a string of the data section: `len equ $ - msg` right after `msg db "text", 10`.' },
    { 'open', 2, 'int', 'Opens (or creates) a file.', { path_arg, { 'int', 'flags', open_flags }, mode_arg },
        'the new file descriptor', 'mode is only read with O_CREAT. Newer code uses `openat` (AT_FDCWD = -100).' },
    { 'close', 3, 'int', 'Closes a file descriptor.', { fd_arg }, '0' },
    { 'stat', 4, 'int', 'Information about a file (size, mode, dates...).', { path_arg, { 'struct stat *', 'statbuf', 'buffer of 144 bytes' } }, '0',
        'st_size is at offset 48 (qword), st_mode at offset 24 (dword).' },
    { 'fstat', 5, 'int', 'Information about an opened file.', { fd_arg, { 'struct stat *', 'statbuf', 'buffer of 144 bytes' } }, '0', 'st_size at offset 48.' },
    { 'lstat', 6, 'int', 'Like stat, about the link itself (not its target).', { path_arg, { 'struct stat *', 'statbuf', 'buffer of 144 bytes' } }, '0' },
    { 'poll', 7, 'int', 'Waits for an event on file descriptors.', { { 'struct pollfd *', 'fds', 'array of { dd fd, dw events, dw revents }' }, { 'unsigned int', 'nfds', 'number of entries' }, { 'int', 'timeout', 'milliseconds, -1 = forever' } },
        'number of ready descriptors, 0 on timeout', 'POLLIN 1, POLLOUT 4.' },
    { 'lseek', 8, 'off_t', 'Moves the position in a file.', { fd_arg, { 'off_t', 'offset', 'bytes' }, { 'unsigned int', 'whence', 'SEEK_SET 0, SEEK_CUR 1, SEEK_END 2' } },
        'the new position', '`lseek(fd, 0, SEEK_END)` gives the size of the file.' },
    { 'mmap', 9, 'void *', 'Maps memory (allocation or file).', { { 'void *', 'addr', 'wanted address, 0 = the kernel chooses' }, { 'size_t', 'length', 'bytes' },
        { 'int', 'prot', 'PROT_READ 1, PROT_WRITE 2, PROT_EXEC 4 (OR them)' }, { 'int', 'flags', 'MAP_SHARED 1, MAP_PRIVATE 2, MAP_FIXED 0x10, MAP_ANONYMOUS 0x20' },
        { 'int', 'fd', 'file, -1 with MAP_ANONYMOUS' }, { 'off_t', 'offset', 'offset in the file, multiple of 4096' } },
        'the address of the mapping', 'malloc without libc: `mmap(0, size, 3, 0x22, -1, 0)` (read + write, private + anonymous). An error is a value in -4095 to -1: test with `cmp rax, -4095` / `jae .error`.' },
    { 'mprotect', 10, 'int', 'Changes the protection of pages.', { { 'void *', 'addr', 'start, aligned on 4096' }, { 'size_t', 'len', 'bytes' }, { 'int', 'prot', 'PROT_READ 1, PROT_WRITE 2, PROT_EXEC 4' } }, '0' },
    { 'munmap', 11, 'int', 'Frees a mapping made by mmap.', { { 'void *', 'addr', 'address returned by mmap' }, { 'size_t', 'length', 'same length as for mmap' } }, '0' },
    { 'brk', 12, 'unsigned long', 'Moves the end of the heap (program break).', { { 'unsigned long', 'brk', 'new end, 0 = only ask the current one' } },
        'the new break (the old one when it failed: no -errno here)', 'Allocate: `brk(0)` → current end, then `brk(end + size)`.' },
    { 'rt_sigaction', 13, 'int', 'Sets the handler of a signal.', { { 'int', 'sig', 'signal number (SIGINT 2, SIGSEGV 11, SIGTERM 15...)' },
        { 'const struct sigaction *', 'act', 'new action: dq handler, dq flags, dq restorer, dq mask' }, { 'struct sigaction *', 'oact', 'old action, 0 = not wanted' }, { 'size_t', 'sigsetsize', 'always 8' } },
        '0', 'Without libc the flags need SA_RESTORER (0x04000000) and a restorer that calls `rt_sigreturn` (15).' },
    { 'rt_sigprocmask', 14, 'int', 'Blocks / unblocks signals.', { { 'int', 'how', 'SIG_BLOCK 0, SIG_UNBLOCK 1, SIG_SETMASK 2' }, { 'const sigset_t *', 'set', 'mask (qword, bit n-1 = signal n)' },
        { 'sigset_t *', 'oset', 'old mask, 0 = not wanted' }, { 'size_t', 'sigsetsize', 'always 8' } }, '0' },
    { 'ioctl', 16, 'int', 'Device specific request (terminal size...).', { fd_arg, { 'unsigned int', 'cmd', 'request (TIOCGWINSZ 0x5413...)' }, { 'unsigned long', 'arg', 'argument / address' } },
        'depends on the request (often 0)' },
    { 'pread64', 17, 'ssize_t', 'Reads at a position without moving the offset.', { fd_arg, { 'char *', 'buf', 'buffer' }, { 'size_t', 'count', 'size of buf' }, { 'off_t', 'pos', 'position in the file' } }, 'number of bytes read' },
    { 'pwrite64', 18, 'ssize_t', 'Writes at a position without moving the offset.', { fd_arg, { 'const char *', 'buf', 'bytes' }, { 'size_t', 'count', 'number of bytes' }, { 'off_t', 'pos', 'position in the file' } }, 'number of bytes written' },
    { 'readv', 19, 'ssize_t', 'Reads into several buffers.', { fd_arg, { 'const struct iovec *', 'vec', 'array of { dq base, dq len }' }, { 'unsigned long', 'vlen', 'number of entries' } }, 'number of bytes read' },
    { 'writev', 20, 'ssize_t', 'Writes several buffers at once.', { fd_arg, { 'const struct iovec *', 'vec', 'array of { dq base, dq len }' }, { 'unsigned long', 'vlen', 'number of entries' } }, 'number of bytes written' },
    { 'access', 21, 'int', 'Checks if a file exists / can be used.', { path_arg, { 'int', 'mode', 'F_OK 0 (exists), X_OK 1, W_OK 2, R_OK 4' } }, '0 when allowed' },
    { 'pipe', 22, 'int', 'Creates a pipe.', { { 'int *', 'fildes', 'array of 2 dwords: [0] = read end, [1] = write end' } }, '0', 'The fds are dwords (int): read them with `mov edi, [fds]`.' },
    { 'sched_yield', 24, 'int', 'Gives the CPU to another thread.', {}, '0' },
    { 'dup', 32, 'int', 'Duplicates a file descriptor.', { fd_arg }, 'the new descriptor (the lowest free one)' },
    { 'dup2', 33, 'int', 'Duplicates oldfd onto newfd (closes newfd first).', { { 'unsigned int', 'oldfd', 'descriptor to copy' }, { 'unsigned int', 'newfd', 'wanted number (1 to redirect stdout)' } }, 'newfd' },
    { 'pause', 34, 'int', 'Sleeps until a signal arrives.', {}, '-EINTR once a handler ran' },
    { 'nanosleep', 35, 'int', 'Sleeps for a duration.', { { 'const struct timespec *', 'rqtp', 'duration: dq seconds, dq nanoseconds' }, { 'struct timespec *', 'rmtp', 'time left if interrupted, 0 = not wanted' } }, '0',
        'In the data: `delay dq 1, 500000000` = 1.5 s.' },
    { 'getpid', 39, 'pid_t', 'Process id of the caller.', {}, 'the pid (never fails)' },
    { 'sendfile', 40, 'ssize_t', 'Copies between two descriptors inside the kernel.', { { 'int', 'out_fd', 'destination' }, { 'int', 'in_fd', 'source (a file)' }, { 'off_t *', 'offset', 'position to read from, 0 = current' }, { 'size_t', 'count', 'bytes' } }, 'number of bytes copied' },
    { 'socket', 41, 'int', 'Creates a socket.', { { 'int', 'family', 'AF_UNIX 1, AF_INET 2, AF_INET6 10' }, { 'int', 'type', 'SOCK_STREAM 1 (TCP), SOCK_DGRAM 2 (UDP)' }, { 'int', 'protocol', '0 = the default one' } }, 'the socket descriptor' },
    { 'connect', 42, 'int', 'Connects a socket to an address.', { { 'int', 'fd', 'socket' }, { 'struct sockaddr *', 'uservaddr', 'address' }, { 'int', 'addrlen', '16 for sockaddr_in' } }, '0', sockaddr_note },
    { 'accept', 43, 'int', 'Waits for and accepts a connection.', { { 'int', 'fd', 'listening socket' }, { 'struct sockaddr *', 'upeer_sockaddr', 'address of the client, 0 = not wanted' }, { 'int *', 'upeer_addrlen', 'size of that buffer, 0 = not wanted' } }, 'the socket of the client' },
    { 'sendto', 44, 'ssize_t', 'Sends data on a socket.', { { 'int', 'fd', 'socket' }, { 'void *', 'buff', 'data' }, { 'size_t', 'len', 'bytes' }, { 'unsigned int', 'flags', '0' },
        { 'struct sockaddr *', 'addr', 'destination (UDP), 0 when connected' }, { 'int', 'addr_len', 'size of addr, 0 when connected' } }, 'number of bytes sent' },
    { 'recvfrom', 45, 'ssize_t', 'Receives data from a socket.', { { 'int', 'fd', 'socket' }, { 'void *', 'ubuf', 'buffer' }, { 'size_t', 'size', 'size of the buffer' }, { 'unsigned int', 'flags', '0' },
        { 'struct sockaddr *', 'addr', 'sender, 0 = not wanted' }, { 'int *', 'addr_len', '0 = not wanted' } }, 'number of bytes received, 0 = connection closed' },
    { 'shutdown', 48, 'int', 'Closes one direction of a connection.', { { 'int', 'fd', 'socket' }, { 'int', 'how', 'SHUT_RD 0, SHUT_WR 1, SHUT_RDWR 2' } }, '0' },
    { 'bind', 49, 'int', 'Gives an address (port) to a socket.', { { 'int', 'fd', 'socket' }, { 'struct sockaddr *', 'umyaddr', 'address' }, { 'int', 'addrlen', '16 for sockaddr_in' } }, '0', sockaddr_note },
    { 'listen', 50, 'int', 'Marks a socket as accepting connections.', { { 'int', 'fd', 'socket' }, { 'int', 'backlog', 'queue length' } }, '0' },
    { 'socketpair', 53, 'int', 'Two connected sockets.', { { 'int', 'family', 'AF_UNIX 1' }, { 'int', 'type', 'SOCK_STREAM 1' }, { 'int', 'protocol', '0' }, { 'int *', 'usockvec', 'array of 2 dwords' } }, '0' },
    { 'setsockopt', 54, 'int', 'Sets an option of a socket.', { { 'int', 'fd', 'socket' }, { 'int', 'level', 'SOL_SOCKET 1' }, { 'int', 'optname', 'SO_REUSEADDR 2' }, { 'char *', 'optval', 'address of the value (a dword 1)' }, { 'int', 'optlen', '4' } }, '0' },
    { 'clone', 56, 'long', 'Creates a thread / process (low level).', { { 'unsigned long', 'flags', 'CLONE_VM 0x100, CLONE_FS 0x200, CLONE_FILES 0x400, CLONE_THREAD 0x10000... + exit signal' },
        { 'unsigned long', 'newsp', 'stack of the child, 0 = the same' }, { 'int *', 'parent_tidptr', 'or 0' }, { 'int *', 'child_tidptr', 'or 0' }, { 'unsigned long', 'tls', 'or 0' } },
        'the child id in the parent, 0 in the child', 'Note the x86-64 order: child_tid before tls.' },
    { 'fork', 57, 'pid_t', 'Duplicates the process.', {}, '**the pid of the child in the parent, 0 in the child**', 'Then `test rax, rax` / `jz .child` / `js .error`.' },
    { 'vfork', 58, 'pid_t', 'fork that shares the memory until the child calls execve / exit.', {}, 'pid of the child in the parent, 0 in the child' },
    { 'execve', 59, 'int', 'Replaces the process by a program.', { { 'const char *', 'filename', 'path of the program' }, { 'const char *const *', 'argv', 'array of strings ending with 0 (argv[0] = name)' },
        { 'const char *const *', 'envp', 'environment, array ending with 0 (can be 0)' } }, '**does not return** on success, -errno otherwise' },
    { 'exit', 60, 'void', 'Ends the calling thread.', { { 'int', 'error_code', 'exit status (0 = success, 0-255)' } }, '**does not return**',
        'Ends only the calling thread: `exit_group` (231) ends the whole process (what the libc exit does). The stdio buffers of the libc are NOT flushed.' },
    { 'wait4', 61, 'pid_t', 'Waits for a child process.', { { 'pid_t', 'upid', 'child pid, -1 = any child' }, { 'int *', 'stat_addr', 'status (dword), 0 = not wanted' }, { 'int', 'options', '0, WNOHANG 1' }, { 'struct rusage *', 'ru', '0' } },
        'the pid of the child that ended', 'Exit code = (status >> 8) & 0xff.' },
    { 'kill', 62, 'int', 'Sends a signal.', { { 'pid_t', 'pid', 'target process' }, { 'int', 'sig', 'SIGINT 2, SIGKILL 9, SIGTERM 15, 0 = only check it exists' } }, '0' },
    { 'uname', 63, 'int', 'Name and version of the system.', { { 'struct new_utsname *', 'name', 'buffer of 6 * 65 bytes' } }, '0' },
    { 'fcntl', 72, 'int', 'Operation on a file descriptor.', { fd_arg, { 'unsigned int', 'cmd', 'F_DUPFD 0, F_GETFD 1, F_SETFD 2, F_GETFL 3, F_SETFL 4' }, { 'unsigned long', 'arg', 'value of the command' } }, 'depends on cmd' },
    { 'fsync', 74, 'int', 'Writes the data of a file to the disk.', { fd_arg }, '0' },
    { 'truncate', 76, 'int', 'Sets the size of a file.', { path_arg, { 'long', 'length', 'new size' } }, '0' },
    { 'ftruncate', 77, 'int', 'Sets the size of an opened file.', { fd_arg, { 'unsigned long', 'length', 'new size' } }, '0' },
    { 'getcwd', 79, 'int', 'Current directory.', { { 'char *', 'buf', 'buffer' }, { 'unsigned long', 'size', 'size of buf' } }, 'length of the path **with its ending 0** (not a pointer like the libc)' },
    { 'chdir', 80, 'int', 'Changes the current directory.', { { 'const char *', 'filename', 'path' } }, '0' },
    { 'fchdir', 81, 'int', 'Changes the current directory to an opened one.', { fd_arg }, '0' },
    { 'rename', 82, 'int', 'Renames / moves a file.', { { 'const char *', 'oldname', 'old path' }, { 'const char *', 'newname', 'new path' } }, '0' },
    { 'mkdir', 83, 'int', 'Creates a directory.', { path_arg, mode_arg }, '0' },
    { 'rmdir', 84, 'int', 'Removes an empty directory.', { path_arg }, '0' },
    { 'creat', 85, 'int', 'Creates a file (open with O_CREAT | O_WRONLY | O_TRUNC).', { path_arg, mode_arg }, 'the new file descriptor' },
    { 'link', 86, 'int', 'Creates a hard link.', { { 'const char *', 'oldname', 'existing file' }, { 'const char *', 'newname', 'new name' } }, '0' },
    { 'unlink', 87, 'int', 'Removes a file.', { path_arg }, '0' },
    { 'symlink', 88, 'int', 'Creates a symbolic link.', { { 'const char *', 'oldname', 'target' }, { 'const char *', 'newname', 'path of the link' } }, '0' },
    { 'readlink', 89, 'ssize_t', 'Reads the target of a symbolic link.', { path_arg, { 'char *', 'buf', 'buffer' }, { 'int', 'bufsiz', 'size of buf' } }, 'number of bytes written, **no ending 0 added**' },
    { 'chmod', 90, 'int', 'Changes the permissions.', { path_arg, mode_arg }, '0' },
    { 'fchmod', 91, 'int', 'Changes the permissions of an opened file.', { fd_arg, mode_arg }, '0' },
    { 'chown', 92, 'int', 'Changes the owner.', { path_arg, { 'uid_t', 'user', 'user id, -1 = unchanged' }, { 'gid_t', 'group', 'group id, -1 = unchanged' } }, '0' },
    { 'umask', 95, 'int', 'Sets the mask of the permissions of new files.', { { 'int', 'mask', 'bits removed (0o022)' } }, 'the old mask (never fails)' },
    { 'gettimeofday', 96, 'int', 'Current time.', { { 'struct timeval *', 'tv', 'dq seconds, dq microseconds' }, { 'struct timezone *', 'tz', '0' } }, '0' },
    { 'getuid', 102, 'uid_t', 'User id.', {}, 'the uid' },
    { 'getgid', 104, 'gid_t', 'Group id.', {}, 'the gid' },
    { 'geteuid', 107, 'uid_t', 'Effective user id.', {}, 'the euid' },
    { 'getegid', 108, 'gid_t', 'Effective group id.', {}, 'the egid' },
    { 'setpgid', 109, 'int', 'Sets the process group.', { { 'pid_t', 'pid', '0 = itself' }, { 'pid_t', 'pgid', '0 = same as pid' } }, '0' },
    { 'getppid', 110, 'pid_t', 'Pid of the parent.', {}, 'the pid of the parent' },
    { 'setsid', 112, 'pid_t', 'Starts a new session (daemon).', {}, 'the new session id' },
    { 'gettid', 186, 'pid_t', 'Thread id.', {}, 'the tid' },
    { 'time', 201, 'time_t', 'Seconds since 1970-01-01.', { { 'time_t *', 'tloc', 'also stored here, 0 = not wanted' } }, 'the time in seconds' },
    { 'futex', 202, 'long', 'Waits / wakes on an address (locks of threads).', { { 'u32 *', 'uaddr', 'address of the dword' }, { 'int', 'op', 'FUTEX_WAIT 0, FUTEX_WAKE 1 (+ 128 PRIVATE)' },
        { 'u32', 'val', 'expected value / number to wake' }, { 'const struct timespec *', 'utime', 'timeout, 0 = forever' }, { 'u32 *', 'uaddr2', '0' }, { 'u32', 'val3', '0' } }, 'depends on op' },
    { 'getdents64', 217, 'long', 'Reads the entries of a directory.', { fd_arg, { 'struct linux_dirent64 *', 'dirent', 'buffer' }, { 'unsigned int', 'count', 'size of the buffer' } },
        'number of bytes filled, 0 at the end', 'Entry: dq inode, dq offset, dw record length (at +16), db type (+18), name at +19.' },
    { 'clock_gettime', 228, 'int', 'Time of a clock.', { { 'clockid_t', 'which_clock', 'CLOCK_REALTIME 0, CLOCK_MONOTONIC 1' }, { 'struct timespec *', 'tp', 'dq seconds, dq nanoseconds' } }, '0' },
    { 'clock_nanosleep', 230, 'int', 'Sleeps on a clock.', { { 'clockid_t', 'which_clock', 'CLOCK_MONOTONIC 1' }, { 'int', 'flags', '0 = relative, TIMER_ABSTIME 1' },
        { 'const struct timespec *', 'rqtp', 'duration / time' }, { 'struct timespec *', 'rmtp', '0' } }, '0, **or the error as a positive number**' },
    { 'exit_group', 231, 'void', 'Ends the whole process (every thread).', { { 'int', 'error_code', 'exit status (0 = success, 0-255)' } }, '**does not return**', 'What the libc `exit` calls (after flushing stdio).' },
    { 'openat', 257, 'int', 'Opens a file relative to a directory.', { { 'int', 'dfd', 'directory fd, AT_FDCWD = -100 for the current one' }, path_arg, { 'int', 'flags', open_flags }, mode_arg }, 'the new file descriptor' },
    { 'mkdirat', 258, 'int', 'Creates a directory relative to a directory.', { { 'int', 'dfd', 'AT_FDCWD = -100' }, path_arg, mode_arg }, '0' },
    { 'unlinkat', 263, 'int', 'Removes a file / directory relative to a directory.', { { 'int', 'dfd', 'AT_FDCWD = -100' }, path_arg, { 'int', 'flag', '0, AT_REMOVEDIR 0x200 for a directory' } }, '0' },
    { 'dup3', 292, 'int', 'dup2 with flags.', { { 'unsigned int', 'oldfd', 'descriptor to copy' }, { 'unsigned int', 'newfd', 'wanted number' }, { 'int', 'flags', 'O_CLOEXEC 0o2000000' } }, 'newfd' },
    { 'pipe2', 293, 'int', 'pipe with flags.', { { 'int *', 'fildes', 'array of 2 dwords' }, { 'int', 'flags', 'O_NONBLOCK 0o4000, O_CLOEXEC 0o2000000' } }, '0' },
    { 'getrandom', 318, 'ssize_t', 'Random bytes from the kernel.', { { 'char *', 'buf', 'buffer' }, { 'size_t', 'count', 'bytes wanted' }, { 'unsigned int', 'flags', '0, GRND_NONBLOCK 1' } }, 'number of bytes filled' },
    { 'memfd_create', 319, 'int', 'Anonymous file in memory.', { { 'const char *', 'uname', 'name (debug only)' }, { 'unsigned int', 'flags', 'MFD_CLOEXEC 1' } }, 'the file descriptor' },
}
M.syscalls = syscalls

--------------------------------------------------------------------------------
-- Directives (NASM)
--------------------------------------------------------------------------------
-- { name, snippet, doc }
local directives = {
    { 'section', 'section ${1:.text}', 'Starts a section: `.text` (code, read / execute), `.data` (initialized data), `.rodata` (constants), `.bss` (zeroed data, reserved with resb...).' },
    { 'global', 'global ${1:_start}', 'Exports a label to the linker (`_start` without libc, `main` with gcc, the functions of a library).' },
    { 'extern', 'extern ${1:printf}', 'Declares a label defined elsewhere (libc function, other file). Call it with `call printf wrt ..plt` in a PIE.' },
    { 'db', '${1:name} db ${2:"text"}, ${3:10}, 0', 'Defines bytes (1 byte each): numbers, chars, strings. `10` = newline, `0` = end of a C string.' },
    { 'dw', '${1:name} dw ${2:0}', 'Defines words (2 bytes).' },
    { 'dd', '${1:name} dd ${2:0}', 'Defines dwords (4 bytes): int, float (`dd 1.5`).' },
    { 'dq', '${1:name} dq ${2:0}', 'Defines qwords (8 bytes): long, pointer, double (`dq 3.14`).' },
    { 'resb', '${1:buffer} resb ${2:256}', 'Reserves bytes in `.bss` (zeroed at start, no space in the file).' },
    { 'resw', '${1:name} resw ${2:1}', 'Reserves words (2 bytes each) in `.bss`.' },
    { 'resd', '${1:name} resd ${2:1}', 'Reserves dwords (4 bytes each) in `.bss`.' },
    { 'resq', '${1:name} resq ${2:1}', 'Reserves qwords (8 bytes each) in `.bss`.' },
    { 'equ', '${1:NAME} equ ${2:value}', 'Constant (no memory). Length of the data above: `len equ $ - msg`.' },
    { 'times', 'times ${1:count} ${2:db 0}', 'Repeats a line: `times 64 db 0`.' },
    { 'align', 'align ${1:16}', 'Pads up to a multiple of n (data, loops).' },
    { 'default rel', 'default rel', 'Every `[label]` becomes rip-relative: position independent code (PIE, the default of gcc).' },
    { 'bits 64', 'bits 64', 'Generates 64-bit code (the default with `-f elf64`).' },
    { '%define', '%define ${1:NAME} ${2:value}', 'Macro of one line (text replaced before assembling).' },
    { '%macro', '%macro ${1:name} ${2:1}\n\t$0\n%endmacro', 'Macro with arguments: `%1`, `%2`... inside, `%%label` = a label unique to each use.' },
    { '%include', '%include "${1:file.inc}"', 'Inserts another file.' },
    { 'struc', 'struc ${1:name}\n\t.${2:field} resq 1\nendstruc', 'Structure: offsets `name.field`, size `name_size`.' },
    { 'byte', 'byte', 'Size of a memory operand: 1 byte (`mov byte [rdi], 0`).' },
    { 'word', 'word', 'Size of a memory operand: 2 bytes.' },
    { 'dword', 'dword', 'Size of a memory operand: 4 bytes.' },
    { 'qword', 'qword', 'Size of a memory operand: 8 bytes (`inc qword [counter]`).' },
    { 'rel', 'rel', 'rip-relative address: `[rel label]` (position independent).' },
    { 'wrt ..plt', 'wrt ..plt', 'Calls a function of a shared library through the PLT: `call printf wrt ..plt` (PIE).' },
    { 'tword', 'tword', 'Size of a memory operand: 10 bytes (x87 `fld tword [x]`).' },
    { 'oword', 'oword', 'Size of a memory operand: 16 bytes (an xmm register).' },
    { 'yword', 'yword', 'Size of a memory operand: 32 bytes (a ymm register, AVX).' },
    { 'zword', 'zword', 'Size of a memory operand: 64 bytes (a zmm register, AVX-512).' },
    { 'abs', 'abs', 'Absolute address: `[abs label]` when `default rel` is on (needs a non-PIE link for a label).' },
    { 'strict', 'strict', 'Keeps the size written for an immediate: `push strict dword 1` (NASM would choose the short form).' },
    { 'nosplit', 'nosplit', '`[nosplit eax*2]`: keeps `eax*2` as an index instead of turning it into `[eax + eax]`.' },
    { 'short', 'short', 'Jump of -128 to +127 bytes (2-byte instruction): `jmp short .loop`.' },
    { 'near', 'near', 'Jump / call with a 32-bit displacement (the default in 64-bit code).' },
    { 'far', 'far', 'Jump / call to another segment (segment:offset): never in a Linux program.' },
    { 'seg', 'seg', '`seg label`: segment of a label (16-bit code only).' },
    { 'wrt', 'wrt', '"With respect to": `label wrt ..plt` / `..got` / `..gotpcrel` / `..gotoff` / `..sym` / `..tlsie` (position independent and thread local symbols).' },
    { 'incbin', 'incbin "${1:file.bin}"', 'Inserts the bytes of a file as they are (`incbin "font.bin", 16, 256`: skip 16 bytes, take 256).' },
    { 'istruc', 'istruc ${1:name}\n\tat ${1:name}.${2:field}, ${3:dq 0}\niend', 'Instance of a `struc` in the data: one `at name.field, value` per field, then `iend`.' },
    { 'at', 'at ${1:name}.${2:field}, ${3:dq 0}', 'Value of one field inside `istruc` / `iend`.' },
    { 'iend', 'iend', 'End of an `istruc`.' },
    { 'endstruc', 'endstruc', 'End of a `struc` (defines `name_size`).' },
    { 'org', 'org ${1:0x7c00}', 'Address the code is loaded at (`-f bin` only: boot sectors, .com files).' },
    { 'cpu', 'cpu ${1:x64}', 'Refuses the instructions of a newer CPU than the one given.' },
    { 'common', 'common ${1:name} ${2:8}', 'Uninitialized variable shared between files (merged by the linker).' },
    { 'absolute', 'absolute ${1:0}', 'Following labels are numbers from that address, no byte emitted (like a `struc`).' },
    { 'alignb', 'alignb ${1:16}', '`align` for `.bss`: reserves instead of writing `nop`.' },
    { 'dt', '${1:name} dt ${2:0.0}', 'Defines a 10-byte x87 float.' },
    { 'do', '${1:name} do ${2:0}', 'Defines octowords (16 bytes).' },
    { 'rest', '${1:name} rest ${2:1}', 'Reserves 10-byte words in `.bss`.' },
    { 'reso', '${1:name} reso ${2:1}', 'Reserves 16-byte words in `.bss`.' },
    -- Preprocessor (runs before the assembly: text and numbers known at assembly time only)
    { '%xdefine', '%xdefine ${1:NAME} ${2:value}', 'Like `%define`, but the value is expanded right now (`%define` expands it at each use).' },
    { '%undef', '%undef ${1:NAME}', 'Removes a `%define`.' },
    { '%assign', '%assign ${1:NAME} ${2:0}', 'Numeric variable of the preprocessor, can be assigned again (`%assign i i+1` in a `%rep`).' },
    { '%if', '%if ${1:condition}\n\t$0\n%endif', 'Assembles the lines when the expression is not 0 (`&&` `||` `^^` `==` `!=` `<` `>`...).' },
    { '%elif', '%elif ${1:condition}', 'Else branch of `%if` with a condition.' },
    { '%else', '%else', 'Else branch of `%if` / `%ifdef`...' },
    { '%endif', '%endif', 'End of `%if` / `%ifdef` / `%ifidn`...' },
    { '%ifdef', '%ifdef ${1:NAME}\n\t$0\n%endif', 'Assembles the lines when the `%define` exists (`nasm -DNAME` included).' },
    { '%ifndef', '%ifndef ${1:NAME}\n\t$0\n%endif', 'Assembles the lines when the `%define` does not exist (include guard of a .inc).' },
    { '%ifidn', '%ifidn ${1:%1}, ${2:rax}\n\t$0\n%endif', 'Same text (case sensitive): `%ifidn %1, rax` in a macro. `%ifidni`: case insensitive.' },
    { '%ifnum', '%ifnum ${1:%1}\n\t$0\n%endif', 'The text is a number. `%ifid`: an identifier, `%ifstr`: a string, `%iftoken`: one token, `%ifempty`: nothing.' },
    { '%ifmacro', '%ifmacro ${1:name}\n\t$0\n%endif', 'The macro exists. `%ifctx`: the current context is the one given.' },
    { '%rep', '%rep ${1:count}\n\t$0\n%endrep', 'Repeats the lines (with `%assign` to count). `%exitrep` leaves the loop.' },
    { '%endrep', '%endrep', 'End of `%rep`.' },
    { '%exitrep', '%exitrep', 'Leaves the current `%rep` loop.' },
    { '%exitmacro', '%exitmacro', 'Leaves the current `%macro` at once (after a `%error`, the rest of the macro is not expanded).' },
    { '%endmacro', '%endmacro', 'End of `%macro`.' },
    { '%imacro', '%imacro ${1:name} ${2:1}\n\t$0\n%endmacro', 'Macro called without caring about the case.' },
    { '%rotate', '%rotate ${1:1}', 'Shifts the arguments of the macro: `%rotate 1` -> `%1` is the old `%2` (walk a variable list of arguments).' },
    { '%local', '%local ${1:name}:${2:qword}', 'Local variable on the stack frame (with `%stacksize`), `name` = `rbp - n`.' },
    { '%push', '%push ${1:context}', 'Opens a context: its `%$name` labels / defines are private to it (nested macros, if / endif macros).' },
    { '%pop', '%pop', 'Closes the context opened by `%push`.' },
    { '%strlen', '%strlen ${1:LEN} ${2:\'text\'}', 'Length of a string, in a define.' },
    { '%substr', '%substr ${1:NAME} ${2:\'text\'} ${3:1}, ${4:2}', 'Part of a string (start at 1, length).' },
    { '%strcat', '%strcat ${1:NAME} ${2:\'a\'}, ${3:\'b\'}', 'Joins strings into a define.' },
    { '%defstr', '%defstr ${1:NAME} ${2:text}', 'Define whose value is the text turned into a string.' },
    { '%error', '%error "${1:message}"', 'Stops the assembly with a message. `%warning`: goes on, `%fatal`: stops at once.' },
    { '%warning', '%warning "${1:message}"', 'Warning of the assembler (goes on).' },
    { '%use', '%use ${1:altreg}', 'Standard macro package: `altreg` (r0-r15 names), `smartalign`, `fp` (float macros), `ifunc`.' },
    { '%pragma', '%pragma ${1:limit} ${2:passes} ${3:1000}', 'Option of the assembler for this file.' },
    { '%line', '%line ${1:1} ${2:"file.c"}', 'Line number and file reported by the errors (generated code).' },
}

--------------------------------------------------------------------------------
-- Operators and special symbols (NASM): what the strange tokens of a line mean (help under the mouse / K)
--------------------------------------------------------------------------------
-- { token, doc }
local symbols = {
    { '$', '**Current address**: where the line starts (instruction or data). `len equ $ - msg` right after `msg db ...` = length of msg. Before a name, `$` makes it a label even if it is a register / keyword: `$rax`.' },
    { '$$', '**Start of the current section**. `$ - $$` = offset inside the section: `times 510 - ($ - $$) db 0` pads a boot sector.' },
    { '+', 'Addition, computed by the assembler (constants, addresses): `[rdi + 8]`, `msg + 1`.' },
    { '-', 'Subtraction / negation, computed by the assembler: `$ - msg`, `[rbp - 8]`.' },
    { '*', 'Multiplication by the assembler; inside `[ ]` the scale of the index: `[rdi + rsi*8]` (1, 2, 4 or 8).' },
    { '/', '**Unsigned** division by the assembler (`-1 / 2` is huge). Signed: `//`.' },
    { '//', '**Signed** division by the assembler: `-7 // 2` = -3. Unsigned: `/`.' },
    { '%', '**Unsigned** modulo by the assembler (a lone `%` between two values). Signed: `%%`. Before a name: the preprocessor (`%define`, `%1`...).' },
    { '%%', 'Between two values: **signed** modulo by the assembler. Before a name (`%%loop`): **label local to one use of a macro** (each expansion gets its own name, the same macro can be used twice).' },
    { '<<', 'Shift left by the assembler: `1 << 4` = 16 (flags: `O_CREAT equ 1 << 6`).' },
    { '>>', '**Logical** shift right by the assembler (zeros come in).' },
    { '<<<', 'Shift left by the assembler (same as `<<`, written next to `>>>`).' },
    { '>>>', '**Arithmetic** shift right by the assembler: the sign is kept (`-16 >>> 2` = -4).' },
    { '&', 'Bitwise AND by the assembler: `size & ~15`.' },
    { '|', 'Bitwise OR by the assembler: `PROT_READ | PROT_WRITE`.' },
    { '^', 'Bitwise XOR by the assembler.' },
    { '~', 'Bitwise NOT by the assembler: `~0xF` = ...FFF0 (`and rsp, ~15` aligns).' },
    { '!', 'Logical NOT in an expression / `%if`: 1 when the value is 0.' },
    { '&&', 'Logical AND in an expression / `%if` (1 or 0).' },
    { '||', 'Logical OR in an expression / `%if` (1 or 0).' },
    { '^^', 'Logical XOR in an expression / `%if`: one of the two is true, not both.' },
    { '==', 'Equal, in an expression / `%if` (`=` works too).' },
    { '=', 'Equal, in an expression / `%if` (same as `==`).' },
    { '!=', 'Not equal, in an expression / `%if` (`<>` works too).' },
    { '<>', 'Not equal, in an expression / `%if` (same as `!=`).' },
    { '<', 'Less than (signed), in an expression / `%if`.' },
    { '>', 'Greater than (signed), in an expression / `%if`.' },
    { '<=', 'Less or equal (signed), in an expression / `%if`.' },
    { '>=', 'Greater or equal (signed), in an expression / `%if`.' },
    { '<=>', 'Signed comparison by the assembler: -1 (less), 0 (equal), 1 (greater).' },
    { '?', 'Ternary of the assembler: `cond ? a : b`. Alone after `db` / `dq` (`buffer db ?`): an undefined value (nothing written in `.bss`).' },
    { ':', 'After a name: a **label** (`main:`, `.loop:`). In an operand: a segment override (`fs:[0]`, thread local storage) or `%if a ? b : c`.' },
    { '[', '**Memory operand**: the value at the address `[base + index*scale + displacement]` (no brackets = the address / the register itself). Size when nothing tells it: `qword [x]`.' },
    { ']', 'End of a memory operand `[...]`.' },
    { ',', 'Separates the operands: destination first in NASM (Intel), `mov dst, src`.' },
    { '.', 'Before a name (`.loop`): **local label**, attached to the last label without a dot (the full name is `function.loop`, usable from elsewhere). `.text` after `section`: a section name.' },
    { '..@', '`..@name`: label that is not attached to the last normal label (a label made by a macro that must not cut the `.local` labels of the code).' },
    { '..start', 'Entry point of a program for the `obj` / `bin` formats (Linux: `_start` + `global _start`).' },
    { '..plt', '`call printf wrt ..plt`: through the PLT of the shared libraries (PIE executable, libc).' },
    { '..got', '`mov rax, [rel var wrt ..got]`: address of a symbol of a shared library, read from the GOT (PIE).' },
    { '..gotpcrel', '`wrt ..gotpcrel`: GOT entry addressed relative to rip (64-bit PIE).' },
    { '..gotoff', '`wrt ..gotoff`: offset from the GOT (32-bit PIC).' },
    { '..sym', '`wrt ..sym`: the symbol itself, not its section (shared libraries).' },
    { '..tlsie', '`wrt ..tlsie`: thread local variable (initial exec model): `mov rax, [rel var wrt ..tlsie]` then `fs:[rax]`.' },
    { '%0', 'In a macro: **number of arguments** given at the call.' },
    { '%00', 'In a macro: the label written before the call of the macro (on the same line).' },
    { '%+', '`a%+b`: glues two tokens into one (`reg%+%1` -> `regx`).' },
    { '%?', 'In a macro: its name as it was called.' },
    { '%??', 'In a macro: its name as it was declared.' },
    { '%$', '`%$name`: label / define **private to the current context** (`%push` / `%pop`). `%$$name`: the context outside it.' },
    { '%{', '`%{1:3}`: arguments 1 to 3 of the macro, `%{-1}`: the last one, `%{2:-1}`: from the 2nd to the last.' },
    { '%[', '`%[expression]`: expands the expression right now (inside `%define`, a name built from pieces: `%[reg]d`).' },
    { '%-', '`%-1`: the **inverted condition code** of argument 1 (`j%-1` with `%1` = `z` gives `jnz`).' },
    { '\'', '`\'text\'`: string or chars, written as they are (no escape). Several chars make a number: `mov eax, \'abcd\'` (little endian).' },
    { '"', '`"text"`: string, written as it is (no escape: `10` for a newline, `0` at the end of a C string).' },
    { '`', '`` `text\\n` ``: string with **C escapes**: `\\n` `\\t` `\\0` `\\\\` `\\`` `\\xNN` `\\u263a` (UTF-8).' },
}

-- __?NAME?__ (the __NAME__ form also works): values known by the assembler
local special = {
    FILE = 'Name of the file being assembled (a string).', LINE = 'Number of the current line.',
    BITS = 'Current mode: 16, 32 or 64 (`bits 64`).', OUTPUT_FORMAT = 'Format given to `-f`: `elf64`, `bin`, `win64`...',
    SECT = 'Name of the current section (as a macro).', DATE = 'Date of the assembly, `"YYYY-MM-DD"`.',
    TIME = 'Time of the assembly, `"HH:MM:SS"`.', PASS = 'Pass of the assembler (1 = labels not known yet, 2 = final).',
    NASM_VER = 'Version of NASM as a string (`"2.16.03"`).', NASM_VERSION_ID = 'Version of NASM as a number (`0x02100300`), for `%if`.',
    NASM_MAJOR = 'Major version of NASM.', NASM_MINOR = 'Minor version of NASM.',
    USE_ALTREG = 'Defined after `%use altreg`.', float32 = '`__?float32?__(1.5)`: the bits of a float, usable as an integer (`mov eax, __?float32?__(1.5)`).',
    float64 = '`__?float64?__(1.5)`: the bits of a double as an integer (`mov rax, __?float64?__(1.5)`).',
    Infinity = 'Floating point infinity (in `dd` / `dq`).', QNaN = 'Quiet NaN (in `dd` / `dq`).', SNaN = 'Signaling NaN.',
    utf16 = '`__?utf16?__("text")`: the string in UTF-16 (`dw __?utf16?__("é")`).', utf32 = '`__?utf32?__("text")`: the string in UTF-32.',
}

--------------------------------------------------------------------------------
-- GAS (AT&T syntax, .s / .S files): its notations (the instructions and registers come from asm-lsp)
--------------------------------------------------------------------------------
local gas_symbols = {
    { '$', '**Immediate** (a value, not an address): `movq $60, %rax`. Without `$`, a number or a label is a memory address: `movq 60, %rax` reads the memory at 60!' },
    { '%', '**Register** prefix: `%rax`, `%edi`, `%xmm0`.' },
    { '(', '**Memory operand**: `disp(base, index, scale)` = `[base + index*scale + disp]` in Intel: `8(%rdi,%rsi,4)`. `label(%rip)`: rip-relative (PIE).' },
    { ')', 'End of a memory operand `disp(base, index, scale)`.' },
    { '*', 'Indirect jump / call: `jmp *%rax`, `call *(%rbx)` (the target is in the register / memory). Between values: multiplication.' },
    { '.', 'Alone in an expression: the **current address** (`len = . - msg`). Before a name: a directive (`.text`, `.globl`).' },
    { '@', '`@function` / `@object` (in `.type`), `@progbits` / `@nobits` (in `.section`), `printf@PLT`, `var@GOTPCREL(%rip)`.' },
    { '#', 'Comment until the end of the line (`/* */` too in a .S file, which goes through the C preprocessor).' },
    { ';', 'Separates two instructions on one line (not a comment in GAS!).' },
    { ',', 'Separates the operands: **source first**, destination last in AT&T (`movq %rsi, %rdi` copies rsi into rdi).' },
    { ':', 'After a name: a label. `1:` is a numeric label, jumped to with `1f` (next one, forward) / `1b` (previous one, backward).' },
    { '\\', '`\\name`: argument of a `.macro` inside its body.' },
    { '=', '`name = value`: constant (same as `.set` / `.equ`).' },
}
local gas_directives = {
    ['.text'] = 'Code section.', ['.data'] = 'Initialized data section.', ['.bss'] = 'Zeroed data section.',
    ['.section'] = '`.section .rodata` / `.section .note.GNU-stack,"",@progbits` (non executable stack).',
    ['.globl'] = 'Exports a label to the linker (`.globl main`).', ['.global'] = 'Same as `.globl`.',
    ['.type'] = '`.type name, @function` / `@object`: kind of the symbol (for the debugger, the PLT).',
    ['.size'] = '`.size name, . - name`: size of the symbol.', ['.byte'] = 'Bytes (1 byte each).',
    ['.word'] = '2-byte values (`.short`, `.hword`).', ['.short'] = '2-byte values.', ['.long'] = '4-byte values (`.int`).',
    ['.int'] = '4-byte values.', ['.quad'] = '8-byte values (pointers, longs).', ['.ascii'] = 'String without the ending 0.',
    ['.asciz'] = 'String **with** an ending 0 (`.string` too).', ['.string'] = 'String with an ending 0.',
    ['.zero'] = '`.zero n`: n bytes at 0.', ['.skip'] = '`.skip n, fill`: n bytes (0 by default).', ['.space'] = 'Same as `.skip`.',
    ['.align'] = 'Alignment (in bytes on x86: `.align 16`).', ['.p2align'] = '`.p2align 4`: aligned on 2^4 = 16 bytes.',
    ['.balign'] = '`.balign 16`: aligned on 16 bytes (always bytes).', ['.comm'] = '`.comm name, size, align`: shared uninitialized variable.',
    ['.lcomm'] = 'Local uninitialized variable in `.bss`.', ['.set'] = '`.set name, value`: constant.', ['.equ'] = '`.equ name, value`: constant.',
    ['.macro'] = '`.macro name arg1, arg2` ... `.endm`: macro (`\\arg1` inside).', ['.endm'] = 'End of `.macro`.',
    ['.rept'] = '`.rept n` ... `.endr`: repeats the lines.', ['.endr'] = 'End of `.rept` / `.irp`.',
    ['.if'] = '`.if expr` ... `.endif`.', ['.ifdef'] = 'The symbol is defined.', ['.endif'] = 'End of `.if`.',
    ['.include'] = 'Inserts another file.', ['.intel_syntax'] = '`.intel_syntax noprefix`: the rest of the file in Intel syntax.',
    ['.att_syntax'] = 'Back to the AT&T syntax.', ['.file'] = 'Name of the source file (debug info).', ['.loc'] = 'Line of the source (debug info).',
    ['.cfi_startproc'] = 'Start of the unwind information of a function (exceptions, backtraces).', ['.cfi_endproc'] = 'End of the unwind information.',
    ['.ident'] = 'Version of the compiler written in the object.', ['.weak'] = 'Weak symbol: replaced by a normal one of the same name.',
}

--------------------------------------------------------------------------------
-- Tokens of a line (what is under the mouse): names, numbers, strings and the operators above
--------------------------------------------------------------------------------
local operators = { '<=>', '<<<', '>>>', '..@', '%%', '%$', '%+', '%??', '%?', '%{', '%[', '%-', '$$', '<<', '>>', '//', '&&', '||',
    '^^', '==', '!=', '<>', '<=', '>=' } -- Longest first; the 1-char ones are any other punctuation

-- Token at the 1-based byte column of a line: text, kind ('word', 'number', 'string', 'symbol', 'preproc', 'special')
local message_directives = { error = true, warning = true, fatal = true }

-- syntax: 'nasm' or 'gas'. Nothing in a comment
function M.token_at(text, column, syntax)
    local comment = syntax == 'gas' and '#' or ';'
    local position = 1
    while position <= #text do
        local char = text:sub(position, position)
        local token, kind
        if char:match('%s') then
            token = text:match('^%s+', position)
        elseif char == comment then
            return nil
        elseif syntax == 'nasm' and text:sub(1, position - 1):match('^%s*%%i?macro%s+%S+%s+$') and text:find('^%d', position) then
            -- %macro name 2-3 / 1-* / 1+: how many arguments the macro takes, the '-' is not a subtraction
            token = text:match('^%d+%-[%d*]+', position) or text:match('^%d+%+', position) or text:match('^%d+', position)
            kind = 'macro_args'
        elseif syntax == 'nasm' and text:sub(1, position - 1):match('^%s*%%(%a+)%s') and message_directives[text:sub(1, position - 1):match('^%s*%%(%a+)%s')] then
            -- Text of a message (%error / %warning / %fatal): words, not code, except the %1 of the macro
            if text:find('^%%[%d%%]', position) then
                token, kind = text:match('^%%%%?[%w_]+', position), 'preproc'
            else
                token = text:match('^[^%s%%]+', position) or char
            end
        elseif char == '"' or char == "'" or char == '`' then
            local finish = text:find(char, position + 1, true)
            token, kind = text:sub(position, finish or #text), 'string'
        elseif syntax == 'nasm' and text:find('^__%??[%a_][%w_]-%??__', position) then
            token, kind = text:match('^(__%??[%a_][%w_]-%??__)', position), 'special'
        elseif text:find('^%d', position) then
            token, kind = text:match('^%d[%w_.]*', position), 'number'
        elseif syntax == 'nasm' and text:find('^%%%%[%a_.]', position) then
            token, kind = text:match('^%%%%[%w_.]+', position), 'preproc' -- %%label
        elseif syntax == 'nasm' and text:find('^%%%$+[%a_.]', position) then
            token, kind = text:match('^%%%$+[%w_.]+', position), 'preproc' -- %$label
        elseif syntax == 'nasm' and text:find('^%%%d', position) then
            token, kind = text:match('^%%%d+', position), 'preproc' -- %1
        elseif syntax == 'nasm' and text:find('^%%%a', position) then
            token, kind = text:match('^%%%a+', position), 'word' -- %define
        elseif syntax == 'nasm' and text:find('^%.%.[%a@]', position) then
            token, kind = text:match('^%.%.@?[%w_.]*', position), 'word' -- ..plt, ..@label
        elseif syntax == 'gas' and text:find('^%%[%a]', position) then
            token, kind = text:match('^%%[%w]+', position), 'word' -- %rax
        elseif char:match('[%a_]') or (char:match('[.@?$]') and text:find('^.[%a_]', position)) then
            token, kind = text:match('^[%a_.@?$][%w_.@?$]*', position), 'word' -- Names, .loop, $rax, ?name ('$', '.', '?' alone: symbols)
        else
            for _, operator in ipairs(operators) do
                if text:sub(position, position + #operator - 1) == operator then token = operator break end
            end
            token, kind = token or char, 'symbol'
        end
        if column >= position and column < position + #token then return kind and token, kind end
        position = position + #token
    end
end

-- '0x41', '41h', '0b101', '101b', '0o17', '17q', '1_000' -> number (nil when it is not one)
local function number_value(token)
    local text = token:gsub('_', ''):lower()
    local digits, base
    if text:match('^0x%x+$') then digits, base = text:sub(3), 16
    elseif text:match('^0b[01]+$') then digits, base = text:sub(3), 2
    elseif text:match('^0[oq][0-7]+$') then digits, base = text:sub(3), 8
    elseif text:match('^0d%d+$') then digits, base = text:sub(3), 10
    elseif text:match('^%d%x*h$') then digits, base = text:sub(1, -2), 16
    elseif text:match('^[01]+[by]$') then digits, base = text:sub(1, -2), 2
    elseif text:match('^[0-7]+[oq]$') then digits, base = text:sub(1, -2), 8
    elseif text:match('^%d+d?$') then digits, base = text:gsub('d$', ''), 10 end
    return digits and tonumber(digits, base)
end

local function number_doc(token)
    local value = number_value(token)
    if not value then
        if token:match('^%d+%.%d*') then return '**Float**  `' .. token .. '` (in `dd` = float, `dq` = double, `dt` = x87; as an integer: `__?float64?__(' .. token .. ')`)' end
        return nil
    end
    local binary = {}
    local rest = value
    repeat
        table.insert(binary, 1, tostring(rest % 2))
        rest = math.floor(rest / 2)
    until rest == 0
    local lines = { '**Number**  `' .. token .. '`', '', '---', '',
        '- decimal `' .. string.format('%d', value) .. '`', '- hexadecimal `0x' .. string.format('%X', value) .. '`',
        '- octal `0o' .. string.format('%o', value) .. '`', '- binary `0b' .. table.concat(binary) .. '`' }
    if value >= 32 and value < 127 then table.insert(lines, "- character `'" .. string.char(value) .. "'`") end
    if value == 10 then table.insert(lines, '- character `\\n` (newline)') end
    for _, call in ipairs(syscalls) do
        if call[2] == value then table.insert(lines, '- system call `sys_' .. call[1] .. '` when it is put in rax') break end
    end
    vim.list_extend(lines, { '', '**Bases**  hex `0x1F` / `1Fh`, binary `0b101` / `101b`, octal `0o17` / `17q`, `_` between digits (`1_000_000`)' })
    return table.concat(lines, '\n')
end
-- Written inside an operand (after the mnemonic), not at the start of a line
local operand_keywords = {}
for _, name in ipairs({ 'byte', 'word', 'dword', 'qword', 'tword', 'oword', 'yword', 'zword', 'rel', 'abs', 'wrt ..plt',
    'wrt', 'strict', 'nosplit', 'short', 'near', 'far', 'seg' }) do
    operand_keywords[name] = true
end
local sections = {
    { '.text', 'Code (read + execute).' }, { '.data', 'Initialized data (read + write): db dw dd dq.' },
    { '.rodata', 'Constants (read only): strings, tables.' }, { '.bss', 'Zeroed data (read + write), reserved with resb / resq: no space in the file.' },
}

--------------------------------------------------------------------------------
-- Snippets
--------------------------------------------------------------------------------
-- { label, snippet, doc }
local snippets = {
    { 'prologue', 'push rbp\nmov rbp, rsp\n$0',
        'Start of a function with a stack frame: saves the frame pointer of the caller, rbp = base of the new frame. After `push rbp` rsp is 16-byte aligned again (the `call` pushed 8 bytes): no `sub rsp` needed to call. Add `sub rsp, N` (N a multiple of 16) only to reserve locals. Undo with `epilogue`.' },
    { 'epilogue', 'mov rsp, rbp\npop rbp\nret', 'End of a function with a frame: frees the locals, restores rbp of the caller, returns (result in rax).' },
    { 'epilogue (leave)', 'leave\nret', 'Same as `mov rsp, rbp` / `pop rbp` / `ret`, shorter.' },
    { 'function', '${1:name}:\n\tpush rbp\n\tmov rbp, rsp\n\t$0\n\tpop rbp\n\tret', 'Function with its frame (arguments in rdi rsi rdx rcx r8 r9, result in rax).' },
    { 'function (locals)', '${1:name}:\n\tpush rbp\n\tmov rbp, rsp\n\tsub rsp, ${2:16}            ; locals\n\t$0\n\tleave\n\tret',
        'Function with local variables at `[rbp - 8]`... (keep the size a multiple of 16).' },
    { 'function (callee-saved)', '${1:name}:\n\tpush rbp\n\tmov rbp, rsp\n\tpush rbx\n\tpush r12             ; rbp + 2 pushes: rsp stays 16-byte aligned\n\t$0\n\tpop r12\n\tpop rbx\n\tpop rbp\n\tret',
        'Function that uses callee-saved registers (rbx r12-r15 must be given back unchanged). Keep an even number of pushes after `push rbp` to stay aligned for the calls.' },
    { 'save callee-saved', 'push rbx\npush r12\npush r13\npush r14\npush r15\n$0\npop r15\npop r14\npop r13\npop r12\npop rbx',
        'Saves / restores every callee-saved register (5 pushes = 40 bytes: add `sub rsp, 8` before a call to stay aligned).' },
    { 'align stack', 'and rsp, -16', 'Aligns rsp on 16 bytes before a `call` (rsp lowered by 0-15 bytes: keep rbp to restore it).' },
    { 'call (libc)', 'xor eax, eax                ; al = vector registers used (variadic)\ncall ${1:printf} wrt ..plt\n$0',
        'Calls a libc function (PIE): arguments in rdi rsi rdx rcx r8 r9 first. al = 0 for a variadic function without floats.' },
    { 'printf', 'lea rdi, [rel ${1:format}]     ; const char *format\nmov rsi, ${2:value}           ; 1st value\nxor eax, eax                ; no float argument\ncall printf wrt ..plt\n$0',
        'printf with one value. `format db "%d", 10, 0` in `.data`. The stack must be 16-byte aligned at the call.' },
    { 'syscall error check', 'test rax, rax\njs ${1:.error}                  ; rax in -4095 to -1 = -errno\n$0', 'Jumps when the last system call failed (its result is negative).' },
    { '_start', 'section .text\nglobal _start\n\n_start:\n\t$0\n\tmov rax, 60             ; sys_exit\n\txor edi, edi            ; status 0\n\tsyscall',
        'Program without libc (`nasm -f elf64 x.asm && ld x.o`). argc at `[rsp]`, argv at `[rsp + 8]`.' },
    { 'main', 'section .text\nglobal main\n\nmain: ; rdi = argc, rsi = argv, rdx = envp, rcx = auxv\n\t$0\n\txor eax, eax            ; return 0\n\tret',
        'Entry point with libc (`nasm -f elf64 x.asm && gcc x.o`): argc in edi, argv in rsi, envp in rdx (rcx = auxv only with the `_start` of libasmatic). No frame: the entry point is not a function to debug. rsp is 8 mod 16 here (the `call` of libc pushed the return address): `sub rsp, 8` / `add rsp, 8` around a `call`, or use `prologue`.' },
    { 'section .data', 'section .data\n${1:message} db "${2:Hello}", 10\n${3:length} equ $ - ${1:message}', 'Initialized data with the length of a string.' },
    { 'section .bss', 'section .bss\n${1:buffer} resb ${2:256}', 'Zeroed data.' },
    { 'section .rodata', 'section .rodata\n${1:format} db "${2:%d}", 10, 0', 'Constants (a C string for printf).' },
    { 'loop (counter)', 'mov rcx, ${1:count}\n${2:.loop}:\n\t$0\n\tdec rcx\n\tjnz ${2:.loop}', 'Loop counted down in rcx (rcx is destroyed by `call` / `syscall`: use rbx / r12 then).' },
    { 'loop (while)', '${1:.while}:\n\tcmp ${2:rax}, ${3:0}\n\tj${4:e} ${5:.end}               ; leave when the condition is false\n\t$0\n\tjmp ${1:.while}\n${5:.end}:', 'While loop: test at the top.' },
    { 'if else', 'cmp ${1:rax}, ${2:0}\nj${3:ne} ${4:.else}                ; inverse condition\n\t$5\n\tjmp ${6:.end}\n${4:.else}:\n\t$0\n${6:.end}:', 'If / else with labels (jump on the inverse condition).' },
    { 'cmp jmp', 'cmp ${1:rax}, ${2:0}\nj${3:e} ${4:.label}', 'Compare then jump.\n\n**Signed** `jl jle jg jge`, **unsigned** `jb jbe ja jae`, `je jne` for both.' },
    { 'strlen', 'xor ${1:rax}, ${1:rax}\n${2:.strlen}:\n\tcmp byte [${3:rdi} + ${1:rax}], 0\n\tje ${4:.strlen_end}\n\tinc ${1:rax}\n\tjmp ${2:.strlen}\n${4:.strlen_end}:\n$0',
        'Length of the C string at rdi, in rax.' },
    { 'memcpy (rep movsb)', 'mov rdi, ${1:dst}\nmov rsi, ${2:src}\nmov rcx, ${3:count}\ncld\nrep movsb\n$0', 'Copies rcx bytes from rsi to rdi.' },
    { 'memset (rep stosb)', 'mov rdi, ${1:dst}\nmov al, ${2:0}\nmov rcx, ${3:count}\ncld\nrep stosb\n$0', 'Fills rcx bytes at rdi with al.' },
    { 'memcpy (rep movsq)', 'mov rdi, ${1:dst}\nmov rsi, ${2:src}\nmov rcx, ${3:count}\ncld\nrep movsq\n$0', 'Copies rcx qwords (8 bytes each) from rsi to rdi.' },
    { 'memset (rep stosq)', 'mov rdi, ${1:dst}\nmov rax, ${2:0}\nmov rcx, ${3:count}\ncld\nrep stosq\n$0', 'Fills rcx qwords at rdi with rax.' },
    { 'memcmp (repe cmpsb)', 'mov rsi, ${1:a}\nmov rdi, ${2:b}\nmov rcx, ${3:count}\ncld\nrepe cmpsb\njne ${4:.different}\n$0',
        'Compares rcx bytes at rsi and rdi: ZF = 1 when equal, `jne` → a difference (at rsi - 1 / rdi - 1).' },
    { 'memchr (repne scasb)', 'mov rdi, ${1:ptr}\nmov al, ${2:char}\nmov rcx, ${3:count}\ncld\nrepne scasb\njne ${4:.not_found}\n$0',
        'Looks for al in rcx bytes at rdi: ZF = 1 when found (rdi one past it), `jne` → not found.' },
    { 'syscall (any)', 'mov rax, ${1:number}\nmov rdi, ${2:arg1}\nmov rsi, ${3:arg2}\nmov rdx, ${4:arg3}\nsyscall\n$0',
        'System call: number in rax, arguments in rdi rsi rdx **r10** r8 r9, result in rax (-errno on error), rcx and r11 destroyed. Type `sys_` for each call with its arguments.' },
}

--------------------------------------------------------------------------------
-- Documentation (markdown)
--------------------------------------------------------------------------------
local function code(lines) return { '', '```nasm', table.concat(lines, '\n'), '```' } end

local function aligned(text, comment) -- 'mov rax, 1' + 'sys_write' -> 'mov rax, 1              ; sys_write'
    return text .. string.rep(' ', math.max(1, comment_column - #text)) .. '; ' .. comment
end

local function instruction_doc(entry)
    local forms = {}
    for _, form in ipairs(entry.forms) do
        local syntax, effect = form:match('^(.-)%s*;%s*(.*)$')
        table.insert(forms, effect and aligned(syntax, effect) or form)
    end
    local lines = { '**Instruction**  `' .. entry.name .. '`' }
    vim.list_extend(lines, code(forms))
    vim.list_extend(lines, { '', '---', '', entry.desc })
    if entry.ops and #entry.ops > 0 then
        vim.list_extend(lines, { '', '**Operands**' })
        for _, op in ipairs(entry.ops) do table.insert(lines, '- `' .. op[1] .. '` — ' .. op[2]) end
    end
    if entry.res then vim.list_extend(lines, { '', '**Result**  ' .. entry.res }) end
    if entry.imp then vim.list_extend(lines, { '', '**Implicit**  ' .. entry.imp }) end
    if entry.flags then vim.list_extend(lines, { '', '**Flags**  ' .. entry.flags }) end
    if entry.note then vim.list_extend(lines, { '', '**Note**  ' .. entry.note }) end
    if entry.att then vim.list_extend(lines, { '', '**AT&T (GAS)**  `' .. entry.att .. '`' }) end
    return table.concat(lines, '\n')
end

local function syscall_prototype(call)
    local args = {}
    for _, arg in ipairs(call[5]) do table.insert(args, arg[1] .. (arg[1]:sub(-1) == '*' and '' or ' ') .. arg[2]) end
    return call[3] .. (call[3]:sub(-1) == '*' and '' or ' ') .. call[1] .. '(' .. (#args > 0 and table.concat(args, ', ') or 'void') .. ');'
end

local function syscall_doc(call)
    local lines = { '**System call**  `' .. call[1] .. '`  — `rax = ' .. call[2] .. '`', '', '```c', syscall_prototype(call), '```', '', '---', '', call[4] }
    if #call[5] > 0 then
        vim.list_extend(lines, { '', '**Arguments**' })
        for index, arg in ipairs(call[5]) do
            table.insert(lines, '- `' .. syscall_registers[index] .. '` ← `' .. arg[1] .. ' ' .. arg[2] .. '` — ' .. arg[3])
        end
    else
        vim.list_extend(lines, { '', '**Arguments**  none' })
    end
    vim.list_extend(lines, { '', '**Returns** in `rax`  ' .. call[6] .. ' — on error `-errno` (rax in -4095 to -1)',
        '', '**Destroyed**  `rcx`, `r11` (every other register is kept)' })
    if call[7] then vim.list_extend(lines, { '', '**Note**  ' .. call[7] }) end
    return table.concat(lines, '\n')
end

local function syscall_snippet(call)
    local lines = { aligned('mov rax, ' .. call[2], 'sys_' .. call[1]) }
    for index, arg in ipairs(call[5]) do
        local text = 'mov ' .. syscall_registers[index] .. ', ' .. arg[2] -- Width of the line once the default text is in
        local line = 'mov ' .. syscall_registers[index] .. ', ${' .. index .. ':' .. arg[2] .. '}'
        table.insert(lines, line .. string.rep(' ', math.max(1, comment_column - #text)) .. '; ' .. arg[1] .. (arg[1]:sub(-1) == '*' and '' or ' ') .. arg[2])
    end
    table.insert(lines, aligned('syscall', 'rax = ' .. call[6]:gsub('%*', ''):gsub(',.*$', '')))
    return table.concat(lines, '\n') .. '\n$0'
end

local function register_doc(reg)
    local size = reg.size == 128 and '128-bit' or (reg.size .. '-bit')
    return '**Register**  `' .. reg.name .. '`  (' .. size .. ')\n\n---\n\n' .. reg.doc
end

local function snippet_doc(label, body, doc)
    local text = body:gsub('%${%d+:([^}]*)}', '%1'):gsub('%$%d+', ''):gsub('\t', '    ')
    return '**Snippet**  `' .. label .. '`\n\n```nasm\n' .. vim.trim(text) .. '\n```\n\n---\n\n' .. doc
end

--------------------------------------------------------------------------------
-- Items of the completion
--------------------------------------------------------------------------------
local function markdown(value) return { kind = 'markdown', value = value } end

local function instruction_snippet(entry)
    if entry.snip then return entry.snip end
    if not entry.ops or #entry.ops == 0 then return entry.name end
    local args = {}
    for index, op in ipairs(entry.ops) do
        if index > 3 or (entry.name == 'imul' and index > 2) then break end
        table.insert(args, '${' .. index .. ':' .. op[1]:gsub('[%[%]%.]', '') .. '}')
    end
    return entry.name .. ' ' .. table.concat(args, ', ')
end

-- After a prefix (contexts 'rep', 'repe', 'lock'): the instructions it applies to; the string ones without operands
-- (movsd / cmpsd: their string form), the locked ones with their snippet
local lockable = {
    add = true, adc = true, ['and'] = true, btc = true, btr = true, bts = true, cmpxchg = true, cmpxchg16b = true, dec = true, inc = true,
    neg = true, ['not'] = true, ['or'] = true, sbb = true, sub = true, xadd = true, xchg = true, xor = true,
}
local prefixed = {
    rep = function(name) return name:match('^movs[bwdq]$') or name:match('^stos[bwdq]$') or name:match('^lods[bwdq]$') end,
    repe = function(name) return name:match('^cmps[bwdq]$') or name:match('^scas[bwdq]$') end,
    lock = function(name) return lockable[name] end,
}
local prefix_contexts = { rep = 'rep', repe = 'repe', repz = 'repe', repne = 'repe', repnz = 'repe', lock = 'lock' }

-- Context of the completion after the word written before the cursor when it is a prefix (rep, repe, repne, lock...), else nil
function M.prefix_context(word) return prefix_contexts[word] end

local cache = {}

-- context: 'mnemonic' (first word of a line), 'operand', 'section' (after 'section'), 'rax' (after 'mov rax,'),
-- 'rep' / 'repe' / 'lock' (after a prefix)
function M.items(context, kinds)
    if cache[context] then return cache[context] end
    local items = {}
    local function add(item) table.insert(items, item) end

    if context == 'mnemonic' then
        for _, entry in ipairs(instructions) do
            add({ label = entry.name, kind = kinds.Keyword, insertText = instruction_snippet(entry), insertTextFormat = 2,
                documentation = markdown(instruction_doc(entry)), data = { tag = 'ins', word = entry.name } })
        end
        for _, call in ipairs(syscalls) do
            add({ label = 'sys_' .. call[1], kind = kinds.Function, insertText = syscall_snippet(call), insertTextFormat = 2,
                documentation = markdown(syscall_doc(call)), data = { tag = 'sys', word = 'sys_' .. call[1] }, detail = 'rax = ' .. call[2] })
        end
        for _, snippet in ipairs(snippets) do
            add({ label = snippet[1], kind = kinds.Snippet, insertText = snippet[2], insertTextFormat = 2,
                documentation = markdown(snippet_doc(snippet[1], snippet[2], snippet[3])), data = { tag = 'snip', word = snippet[1] } })
        end
        for _, directive in ipairs(directives) do
            add({ label = directive[1], kind = kinds.Module, insertText = directive[2], insertTextFormat = 2,
                documentation = markdown('**Directive**  `' .. directive[1] .. '`\n\n---\n\n' .. directive[3]), data = { tag = 'dir', word = directive[1] } })
        end
    elseif prefixed[context] then
        for _, entry in ipairs(instructions) do
            if prefixed[context](entry.name) then
                add({ label = entry.name, kind = kinds.Keyword, insertText = context == 'lock' and instruction_snippet(entry) or entry.name, insertTextFormat = 2,
                    documentation = markdown(instruction_doc(entry)), data = { tag = 'ins', word = entry.name } })
            end
        end
    elseif context == 'section' then
        for _, section in ipairs(sections) do
            add({ label = section[1], kind = kinds.Module, documentation = markdown('**Section**  `' .. section[1] .. '`\n\n---\n\n' .. section[2]), data = { tag = 'dir', word = section[1] } })
        end
    else
        if context == 'rax' then -- 'mov rax, ' : the number of a system call
            for _, call in ipairs(syscalls) do
                add({ label = call[2] .. ' sys_' .. call[1], match = 'sys_' .. call[1] .. ' ' .. call[2], kind = kinds.Constant,
                    insertText = tostring(call[2]) .. '                  ; sys_' .. call[1], documentation = markdown(syscall_doc(call)), data = { tag = 'sys', word = 'sys_' .. call[1] } })
            end
            cache[context] = items
            return items
        end
        for _, name in ipairs(register_order) do
            add({ label = name, kind = kinds.Variable, documentation = markdown(register_doc(registers[name])), data = { tag = 'reg', word = name } })
        end
        for _, directive in ipairs(directives) do
            if operand_keywords[directive[1]] then -- Sizes, rel / abs, wrt ..plt, strict, short...
                add({ label = directive[1], kind = kinds.Keyword, documentation = markdown('**Keyword**  `' .. directive[1] .. '`\n\n---\n\n' .. directive[3]), data = { tag = 'dir', word = directive[1] } })
            end
        end
    end
    cache[context] = items
    return items
end

--------------------------------------------------------------------------------
-- Labels of the buffer (call / jmp targets), with the ';' comments written above them
--------------------------------------------------------------------------------
local label_cache = {}
local include_cache = {} -- path -> { mtime, lines, labels }

-- Where a name can be written: first match wins (kind: label, const = equ / %define / %assign, data, macro, struct)
local name_patterns = {
    { '^%s*([%a_.$?@][%w_.$?@]*):', 'label' },
    { '^%s*global%s+([%w_.]+)', 'label' },
    { '^%s*extern%s+([%w_.]+)', 'label' },
    { '^%s*([%a_][%w_]*)%s+equ%s', 'const' },
    { '^%s*%%[ix]?define%s+([%a_.$?@][%w_.$?@]*)', 'const' },
    { '^%s*%%assign%s+([%a_][%w_]*)', 'const' },
    { '^%s*%%i?macro%s+([%a_.$?@][%w_.$?@]*)', 'macro' },
    { '^%s*struc%s+([%a_][%w_]*)', 'struct' },
    { '^%s*([%a_][%w_]*)%s+d[bwdq]%s', 'data' },
    { '^%s*([%a_][%w_]*)%s+res[bwdq]%s', 'data' },
    { '^%s*([%a_][%w_]*)%s+times%s', 'data' },
}

-- Names of the lines with the ';' comments written above them (file: where they are when it is not the buffer)
local function scan_names(lines, file, local_names)
    local labels, seen = {}, {}
    for row, line in ipairs(lines) do
        local name, kind
        for _, pattern in ipairs(name_patterns) do
            name = line:match(pattern[1])
            if name then kind = pattern[2] break end
        end
        local is_local = name and name:sub(1, 1) == '.'
        if name and not registers[name] and not seen[name] and (local_names or (not is_local and not line:match('^%s*extern'))) then
            seen[name] = true
            local comments = {}
            local above = row - 1
            while above >= 1 and lines[above]:match('^%s*;') do
                table.insert(comments, 1, (lines[above]:gsub('^%s*;+%s?', '')))
                above = above - 1
            end
            local trailing = line:match(';%s*(.*)$')
            if trailing then table.insert(comments, trailing) end
            table.insert(labels, { name = name, row = row, text = vim.trim(line), doc = table.concat(comments, '\n'), kind = kind, file = file })
        end
    end
    return labels
end

-- Names of an included file (read again when it changed)
local function included_file(path)
    local stat = vim.uv.fs_stat(path)
    if not stat then return { lines = {}, labels = {} } end
    local cached = include_cache[path]
    if cached and cached.mtime == stat.mtime.sec then return cached end
    local lines = {}
    local file = io.open(path, 'r')
    if file then
        for line in file:lines() do table.insert(lines, line) end
        file:close()
    end
    cached = { mtime = stat.mtime.sec, lines = lines, labels = scan_names(lines, path, false) }
    include_cache[path] = cached
    return cached
end

-- Names of the files the buffer includes (%include "x.inc": next to the file, the root of the project, include / src, the
-- -I of CMake / Makefile, absolute path), and of the files they include
local function included_names(buf, lines)
    local name = vim.api.nvim_buf_get_name(buf)
    local found = {}
    if name == '' then return found end
    local project = require('matching.project')
    local visited = {}
    local function walk(file, file_lines, depth)
        for _, line in ipairs(file_lines) do
            local path = line:match('^%s*%%include%s*["\']([^"\']+)["\']')
            local full = path and project.resolve(file, path)
            if full and not visited[full] then
                visited[full] = true
                local entry = included_file(full)
                vim.list_extend(found, entry.labels)
                if depth < 4 then walk(full, entry.lines, depth + 1) end
            end
        end
    end
    walk(name, lines, 1)
    return found
end

function M.labels(buf)
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    local cached = label_cache[buf]
    if cached and cached.tick == tick and os.time() - cached.time < 3 then return cached.labels end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, 20000, false)
    local labels = scan_names(lines, nil, true)
    local seen = {}
    for _, label in ipairs(labels) do seen[label.name] = true end
    for _, label in ipairs(included_names(buf, lines)) do -- The data of the included files, after the ones of the file
        if not seen[label.name] then
            seen[label.name] = true
            table.insert(labels, label)
        end
    end
    label_cache[buf] = { tick = tick, time = os.time(), labels = labels }
    return labels
end

local function label_doc(label)
    local title = { label = 'Label', const = 'Constant', data = 'Data', macro = 'Macro', struct = 'Structure' }
    local place = label.file and (' *' .. vim.fn.fnamemodify(label.file, ':t') .. ':' .. label.row .. '*') or (' *line ' .. label.row .. '*')
    local text = '**' .. (title[label.kind] or 'Label') .. '**  `' .. label.name .. '` ' .. place .. '\n\n```nasm\n' .. label.text .. '\n```'
    if label.doc ~= '' then text = text .. '\n\n---\n\n' .. label.doc end
    return text
end

-- The macros of the file and of its includes, at the start of a line (like an instruction)
function M.macro_items(buf, kinds)
    local items = {}
    for _, label in ipairs(M.labels(buf)) do
        if label.kind == 'macro' then
            table.insert(items, { label = label.name, kind = kinds.Function or kinds.Reference, documentation = markdown(label_doc(label)), data = { tag = 'mac', word = label.name } })
        end
    end
    return items
end

-- Colours of the names the file and its includes define, as syntax keywords of the buffer (nasm.vim coloured them as
-- labels): the calls of a %macro in Macro, the %define / %assign / equ names in Constant; given again when they change
local syntax_groups = { macro = 'nasmUserMacro', const = 'nasmUserConstant' }
local syntax_options = { -- Words ':syntax keyword' reads as its options, not as names
    cchar = true, conceal = true, concealends = true, contained = true, containedin = true, contains = true, display = true,
    excludenl = true, extend = true, fold = true, keepend = true, nextgroup = true, oneline = true, skipempty = true,
    skipnl = true, skipwhite = true, transparent = true,
}
local syntax_state = {} -- buf -> { key = the names given to the syntax, timer }

local function update_syntax_names(buf)
    local state = syntax_state[buf]
    if not state or not vim.api.nvim_buf_is_valid(buf) or vim.b[buf].current_syntax ~= 'nasm' then return end
    local names = { macro = {}, const = {} }
    for _, label in ipairs(M.labels(buf)) do
        local list = names[label.kind]
        if list and not syntax_options[label.name] and label.name:match('^[%w_.$?@#~]+$') then table.insert(list, label.name) end
    end
    local key = table.concat(names.macro, ' ') .. '|' .. table.concat(names.const, ' ')
    if state.key == key then return end
    state.key = key
    vim.api.nvim_buf_call(buf, function()
        vim.cmd('silent! syntax clear nasmUserMacro nasmUserConstant')
        vim.cmd('syntax case match')
        for kind, group in pairs(syntax_groups) do
            for first = 1, #names[kind], 100 do
                vim.cmd('syntax keyword ' .. group .. ' ' .. table.concat(names[kind], ' ', first, math.min(first + 99, #names[kind])))
            end
        end
    end)
end

local function schedule_syntax_names(buf, delay)
    local state = syntax_state[buf]
    if not state then return end
    state.timer = state.timer or vim.uv.new_timer()
    state.timer:stop()
    state.timer:start(delay, 0, vim.schedule_wrap(function() update_syntax_names(buf) end))
end

-- Called by after/syntax/nasm.vim each time the NASM syntax is set on a buffer (it starts empty: the names are given again)
function M.syntax_names(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    local state = syntax_state[buf]
    if not state then
        state = {}
        syntax_state[buf] = state
        local group = vim.api.nvim_create_augroup('AsmSyntaxNames', { clear = false })
        vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave', 'BufEnter', 'BufWritePost' }, { -- BufEnter: an include edited
            group = group, buffer = buf, callback = function() schedule_syntax_names(buf, 300) end,
        })
        vim.api.nvim_create_autocmd('BufWipeout', {
            group = group, buffer = buf, once = true,
            callback = function()
                if state.timer then state.timer:close() end
                syntax_state[buf] = nil
            end,
        })
    end
    state.key = nil
    schedule_syntax_names(buf, 0)
end

function M.label_items(buf, kinds)
    local by_kind = {
        label = kinds.Reference, const = kinds.Constant or kinds.Reference, data = kinds.Variable or kinds.Reference,
        macro = kinds.Function or kinds.Reference, struct = kinds.Struct or kinds.Reference,
    }
    local items = {}
    for _, label in ipairs(M.labels(buf)) do
        table.insert(items, { label = label.name, kind = by_kind[label.kind] or kinds.Reference, documentation = markdown(label_doc(label)), data = { tag = 'lbl', word = label.name } })
    end
    return items
end

--------------------------------------------------------------------------------
-- Help of a word (hover / K)
--------------------------------------------------------------------------------
local by_name = nil

local function index_names()
    by_name = {}
    for _, entry in ipairs(instructions) do by_name[entry.name] = by_name[entry.name] or instruction_doc(entry) end
    for _, call in ipairs(syscalls) do by_name['sys_' .. call[1]] = syscall_doc(call) end
    for name, reg in pairs(registers) do by_name[name] = register_doc(reg) end
    for _, directive in ipairs(directives) do
        by_name[directive[1]] = by_name[directive[1]] or ('**Directive**  `' .. directive[1] .. '`\n\n---\n\n' .. directive[3])
    end
    for _, directive in ipairs(directives) do -- 'default rel', 'bits 64': found from their first word too
        local first = directive[1]:match('^(%S+)%s')
        if first then by_name[first] = by_name[first] or by_name[directive[1]] end
    end
    for _, section in ipairs(sections) do by_name[section[1]] = '**Section**  `' .. section[1] .. '`\n\n---\n\n' .. section[2] end
    for _, symbol in ipairs(symbols) do
        by_name[symbol[1]] = by_name[symbol[1]] or ('**Operator**  `' .. symbol[1] .. '`\n\n---\n\n' .. symbol[2])
    end
end

local function special_doc(token)
    local name = token:match('^__%??([%w_]-)%??__$')
    local text = name and special[name]
    return text and ('**Special symbol**  `' .. token .. '`\n\n---\n\n' .. text .. '\n\n`__?' .. name .. '?__` and `__' .. name .. '__` are the same.')
end

local symbol_text = {} -- token -> its explanation
for _, symbol in ipairs(symbols) do symbol_text[symbol[1]] = symbol[2] end

-- Help of the tokens made of signs: %%label, %$label, %1, ..@label, strings, numbers, __?FILE?__
local function token_help(word, kind)
    if kind == 'number' then return number_doc(word) end
    if kind == 'special' then return special_doc(word) end
    if kind == 'macro_args' then
        return '**Number of arguments**  `' .. word .. '`\n\n---\n\n`%macro name N` takes exactly N arguments, `N-M` from N to M (the missing ones are empty, or take a default value written after), `N-*` N or more, `N+` N or more with the last one taking the rest of the line (commas included).'
    end
    if kind == 'string' then return '**String**  ' .. (word:sub(1, 1) == '`' and 'with escapes' or 'as written') .. '\n\n---\n\n' .. symbol_text[word:sub(1, 1)] end
    if kind == 'preproc' then
        if word:match('^%%%%') then
            return '**Label local to the macro**  `' .. word .. '`\n\n---\n\nEach use of the macro gets its own copy of the label: the same macro can be used twice in a function without a duplicate label.'
        end
        if word:match('^%%%$') then return '**Context-local name**  `' .. word .. '`\n\n---\n\n' .. symbol_text['%$'] end
        if by_name[word] then return by_name[word] end
        return '**Macro argument**  `' .. word .. '`\n\n---\n\nArgument ' .. word:sub(2) .. ' given to the macro (`%1` = the first). `%0` = how many were given.'
    end
    if word:match('^%.%.@') then return '**Macro label**  `' .. word .. '`\n\n---\n\n' .. symbol_text['..@'] end
end

-- The number put in rax / eax above a 'syscall' (looked for up to 15 lines above, until a label or another syscall)
local function syscall_above(buf, row)
    local first = math.max(0, row - 16)
    local lines = vim.api.nvim_buf_get_lines(buf, first, row - 1, false)
    for index = #lines, 1, -1 do
        local line = lines[index]:gsub(';.*$', '')
        if line:match('^%s*syscall') or line:match('^%s*[%w_.]+:') then return end
        local value = line:match('^%s*mov%s+[re]?ax%s*,%s*(%w+)') or line:match('^%s*xor%s+[re]?ax%s*,%s*[re]?ax')
        if value then
            local number = tonumber(value) or (line:match('xor') and 0)
            for _, call in ipairs(syscalls) do
                if call[2] == number then return call end
            end
            return
        end
    end
end

-- Markdown help of the token at (row: 1-based line) of buf, nil when unknown (kind: of M.token_at)
function M.help(buf, word, row, kind)
    if not by_name then index_names() end
    local special_help = token_help(word, kind)
    if special_help then return special_help end
    local lower = word:lower()
    if lower == 'syscall' and row then
        local call = syscall_above(buf, row)
        if call then return syscall_doc(call) .. '\n\n---\n\n' .. by_name.syscall end
    end
    if by_name[lower] then return by_name[lower] end
    local name = word:gsub('^%$', '') -- $rax: a label named like a register
    for _, label in ipairs(M.labels(buf)) do
        if label.name == name then return label_doc(label) end
    end
end

-- GAS (AT&T): its notations, directives, registers (%rax) and numbers; nil for the rest (asm-lsp answers)
function M.gas_help(word, kind)
    if not by_name then index_names() end
    if kind == 'number' then return number_doc(word) end
    if kind == 'symbol' then
        for _, symbol in ipairs(gas_symbols) do
            if symbol[1] == word then return '**Operator (AT&T)**  `' .. word .. '`\n\n---\n\n' .. symbol[2] end
        end
        return nil
    end
    if gas_directives[word] then return '**Directive**  `' .. word .. '`\n\n---\n\n' .. gas_directives[word] end
    local register = word:match('^%%(%w+)$')
    if register and registers[register:lower()] then
        return register_doc(registers[register:lower()]) .. '\n\n**AT&T**  written `%' .. register:lower() .. '`, the destination is the **last** operand.'
    end
end

return M
