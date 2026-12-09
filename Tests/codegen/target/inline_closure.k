// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IR < %t.d/ir/inline_closure.ll
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/o0
// RUN: %FileCheck %s --check-prefix=CLO < %t.d/o0/inline_closure.ll
// RUN: %kairo %s --emit=asm -O2 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/asm
// RUN: %FileCheck %s --check-prefix=ASM < %t.d/asm/inline_closure.s
//
// Inlining: a `@target` function is never inlined into a caller
// without its features, so a baseline caller keeps the call; an
// operator-only `inline` helper inlined into a `@target` caller is lowered
// with the caller's features. A closure written in a `@target`
// function is its own function built at the file's level.

// By pointer: a 256-bit value by value between `k` and the helper would be
// a by-value level mismatch error wherever the call is not inlined.
pub inline fn twice(p: *__builtin_i32x8) { *p = *p + *p }

@target("avx2")
pub fn k(p: *__builtin_i32x8) { twice(p) }

// IR-LABEL: define {{.*}}@_ZN14inline_closure6caller{{.*}}(
// IR: call void @_ZN14inline_closure1k
pub fn caller(p: *__builtin_i32x8) { unsafe k(p) }

// The helper inlined into `k` is AVX2 there.
// ASM-LABEL: _ZN14inline_closure1k{{.*}}:
// ASM: vpaddd {{.*}}%ymm
// ASM: ret

// CLO: define {{.*}}@_ZN14inline_closure5outer{{.*}} #[[OUTER:[0-9]+]]
// CLO: define internal {{.*}}@"_ZZN14inline_closure5outer{{.*}}clEi"({{.*}} #[[CLO:[0-9]+]]
@target("avx2")
pub fn outer(x: i32) -> i32 {
    var c = fn (y: i32) -> i32 { return y + 1 }
    return c(x)
}

fn main() -> i32 { return 0 }

// CLO-DAG: attributes #[[OUTER]] = {{{.*}}"target-features"="+avx,+avx2,
// CLO-DAG: attributes #[[CLO]] = {{{.*}}"target-features"="+cmov,+cx8,+fxsr,+mmx,+sse,+sse2,+x87"
