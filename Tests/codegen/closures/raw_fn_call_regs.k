// A call through a raw `unsafe fn` field passes its arguments in registers
//. A frame struct that holds its allocator's functions as `unsafe fn`
// pointers (as the scope allocator's frame does) makes `f->alloc(size, align)` one
// indirect call with `size` and `align` moved into the argument registers.
// As `fn` values (`__kairo_fn`, three words) the same call loaded the
// object word, branched on it, and spilled both arguments to the stack to
// pass their addresses (`A&&...`) to the ops table. The pointer type is
// noexcept, so with no landing pad to keep the frame the call is a tail
// jump. `through_frame` is never called here, so -O2 keeps its body as
// written.

struct RawFrame {
    var alloc:   @unwind(never) unsafe fn(usize, usize) -> unsafe *u8
    var free:    @unwind(never) unsafe fn(unsafe *u8, usize, usize)
    var resize:  @unwind(never) unsafe fn(unsafe *u8, usize, usize, usize) -> bool
    var realloc: @unwind(never) unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8
}

fn through_frame(f: unsafe *RawFrame, size: usize, align: usize) -> unsafe *u8 {
    unsafe { return f->alloc(size, align) }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-objdump
// RUN: rm -rf %t.d
// RUN: { %kairo %s --target=x86_64-linux-musl -c -O2 --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: %objdump -d --no-show-raw-insn %t.d/raw_fn_call_regs.o | awk '/through_frame.*>:/,/^$/' > %t.asm
// RUN: %FileCheck %s --check-prefix=ASM < %t.asm
// ASM: through_frame
// ASM-NOT: (%rsp)
// ASM-NOT: test
// ASM: movq {{\(?}}%rdi{{\)?}}, %rax
// ASM-NEXT: movq %rsi, %rdi
// ASM-NEXT: movq %rdx, %rsi
// ASM-NEXT: jmpq *{{\(?}}%rax{{\)?}}
// ASM-NOT: (%rsp)
// ASM-NOT: __clang_call_terminate
