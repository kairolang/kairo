// The owning string's hot paths, linked -O2 for x86_64-linux-musl, pinned
// by instruction. Each k_* is one operation behind @no_inline so its code
// can be read on its own.

@no_inline fn k_lit() -> string { return "hello" }
@no_inline fn k_copy(const s: string) -> string { return s.copy() }
@no_inline fn k_size(const s: string) -> usize { return s.size() }
@no_inline fn k_empty(const s: string) -> bool { return s.is_empty() }
@no_inline fn k_index(const s: string, i: usize) -> char { return s[i] }
@no_inline fn k_push(s: *string, c: char) { s->push(c) }
@no_inline fn k_append(s: *string, const t: string) { (*s) += t }
@no_inline fn k_eq(const a: string, const b: string) -> bool { return a == b }
@no_inline fn k_lt(const a: string, const b: string) -> bool { return a < b }
@no_inline fn k_drop(s: *string) { var t = (*s).copy() }

fn main() -> i32 {
    var a = k_lit()
    var b = k_copy(a)
    var s = string()
    for var i: usize = 0; i < 100; ++i { k_push(&s, 'a'); k_append(&s, b) }
    k_drop(&s)
    var r: usize = 0
    if k_eq(a, b) { r += 1 }
    if k_lt(s, a) { r += 1 }
    if !k_empty(s) { r += 1 }
    return (k_size(s) / 100 + r + k_index(s, 0) as usize - 97) as i32   // 6 + 3 == 9
}

// --- lit wiring -----------------------------------------------------------
// Instruction pins, x86_64-linux-musl -O2 (as Tests/alloc/perf.k). A string
// is two words, the byte pointer and a meta word (length << 3 | flags), and
// is returned in rax:rdx.
//   k_lit    a literal is the static block's address and its meta word: no
//            call, no allocation.
//   k_copy   copying a literal returns its two words; a view or an owned
//            string of at least one byte is copied out of line (to_owned_).
//   k_size / k_empty   one load (and a shift / a compare).
//   k_index  `s[i]` is the char starting at byte i: a bounds compare, one
//            load and a sign test; a trap and the multi-byte decode are out
//            of line.
//   k_push   an ASCII char into an owned string with room: no frame, no
//            call; the char and its NUL are one two-byte store. Anything
//            else calls push_slow_.
//   k_append `+=` with room: the bounds test, then a tail call to memcpy;
//            anything else calls append_slow_.
//   k_eq     `==`: the length test first; short strings compare inline,
//            pointer identity (copies of one literal) is tested before bcmp.
//   k_drop   a copy of a borrowed string, then its destructor.
// REQUIRES: clang, llvm-objdump, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d
// RUN: %kairo %s --target=x86_64-linux-musl -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 9
// RUN: %objdump -d --no-show-raw-insn %t.exe > %t.asm
// RUN: %FileCheck %s --check-prefix=PIN < %t.asm
// PIN-LABEL: 5k_litEv>:
// PIN-NEXT: leaq {{.*}}(%rip), %rax
// PIN-NEXT: addq $0x8, %rax
// PIN-NEXT: movl $0x2d, %edx
// PIN-NEXT: retq
// PIN-LABEL: 6k_copyER{{.*}}>:
// PIN-NEXT: movq 0x8(%rdi), %rdx
// PIN-NEXT: movl %edx, %eax
// PIN-NEXT: andl $0x3, %eax
// PIN-NEXT: cmpl $0x1, %eax
// PIN-NEXT: jne
// PIN-NEXT: movq (%rdi), %rax
// PIN-NEXT: retq
// PIN: callq {{.*}}9to_owned_E
// PIN-LABEL: 6k_sizeER{{.*}}>:
// PIN-NEXT: movq 0x8(%rdi), %rax
// PIN-NEXT: shrq $0x3, %rax
// PIN-NEXT: retq
// PIN-LABEL: 7k_emptyER{{.*}}>:
// PIN-NEXT: cmpq $0x8, 0x8(%rdi)
// PIN-NEXT: setb %al
// PIN-NEXT: retq
// PIN-LABEL: 7k_indexER{{.*}}>:
// PIN-NEXT: movq 0x8(%rdi), %rdx
// PIN-NEXT: shrq $0x3, %rdx
// PIN-NEXT: cmpq %rdx, %rsi
// PIN-NEXT: jae
// PIN-NEXT: movq (%rdi), %rdi
// PIN-NEXT: movsbl (%rdi,%rsi), %eax
// PIN-NEXT: testl %eax, %eax
// PIN-NEXT: js
// PIN-NEXT: retq
// PIN-NEXT: pushq %rax
// PIN-NEXT: movq %rsi, %rdi
// PIN-NEXT: movq %rdx, %rsi
// PIN-NEXT: callq {{.*}}11index_fail_E
// PIN-NEXT: addq %rsi, %rdi
// PIN-NEXT: jmp {{.*}}11index_wide_E
// PIN-LABEL: 6k_pushEP{{.*}}>:
// PIN-NEXT: movq (%rdi), %rax
// PIN-NEXT: movq 0x8(%rdi), %rdx
// PIN-NEXT: cmpl $0x7f, %esi
// PIN-NEXT: ja
// PIN-NEXT: movl %edx, %ecx
// PIN-NEXT: andl $0x2, %ecx
// PIN-NEXT: je
// PIN-NEXT: movq %rdx, %rcx
// PIN-NEXT: shrq $0x3, %rcx
// PIN-NEXT: cmpq -0x10(%rax), %rcx
// PIN-NEXT: jae
// PIN-NEXT: movw %si, (%rax,%rcx)
// PIN-NEXT: addq $0x8, %rdx
// PIN-NEXT: movq %rdx, 0x8(%rdi)
// PIN-NEXT: retq
// PIN-NOT: retq
// PIN: callq {{.*}}10push_slow_E
// PIN-LABEL: 8k_appendEP{{.*}}>:
// PIN-NOT: {{callq|retq}}
// PIN: jmp {{.*}}<memcpy>
// PIN-NOT: retq
// PIN: callq {{.*}}12append_slow_E
// PIN-LABEL: 4k_eqER{{.*}}>:
// PIN-NEXT: movq 0x8(%rdi), %rax
// PIN-NEXT: movq %rax, %rdx
// PIN-NEXT: shrq $0x3, %rdx
// PIN-NEXT: movq 0x8(%rsi), %rcx
// PIN-NEXT: shrq $0x3, %rcx
// PIN-NEXT: cmpq %rcx, %rdx
// PIN-NEXT: jne
// PIN-NOT: call
// PIN: cmpq %rsi, %rdi
// PIN-NEXT: je
// PIN-NEXT: pushq %rax
// PIN-NEXT: callq {{.*}}<bcmp>
// PIN-NEXT: testl %eax, %eax
// PIN-NEXT: sete %al
// PIN-LABEL: 6k_dropEP{{.*}}>:
// PIN: callq {{.*}}9to_owned_E
