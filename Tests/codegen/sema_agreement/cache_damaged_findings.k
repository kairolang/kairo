// The findings stored beside an object place each call by file, offset and
// length. A place that is not in its file (here an offset whose sum with the
// length wraps past zero), or is not a number, means the text is damaged: the
// TU compiles and finds the calls again, and no warning is put at a place read
// from it.

import std::io::println

fn chosen(x: i32) -> i32 { return x + 1 }
fn other(x: i32) -> i32 { return x + 100 }

fn main() -> i32 {
    println(f"{chosen(1)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: clang
//
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -fsema-agreement -o %t.d/a --cache-dir %t.d/c --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=COLD
// COLD: cache_damaged_findings.k:13:16: warning [I012W]
// RUN: cat %t.d/c/kairo-cache-v*/*/objects/*.agree > %t.d/whole
//
// RUN: sed -e 's/^finding callee 0 [0-9]* /finding callee 0 18446744073709551615 /' %t.d/whole > %t.d/wraps
// RUN: not cmp -s %t.d/whole %t.d/wraps
// RUN: cp %t.d/wraps "$(ls %t.d/c/kairo-cache-v*/*/objects/*.agree)"
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -v -fsema-agreement -o %t.d/a --cache-dir %t.d/c --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=AGAIN
//
// RUN: sed -e 's/^finding callee 0 [0-9]* /finding callee 0 x /' %t.d/whole > %t.d/word
// RUN: not cmp -s %t.d/whole %t.d/word
// RUN: cp %t.d/word "$(ls %t.d/c/kairo-cache-v*/*/objects/*.agree)"
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -v -fsema-agreement -o %t.d/a --cache-dir %t.d/c --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=AGAIN
//
// AGAIN: incremental: compiling {{.*}}cache_damaged_findings
// AGAIN: cache_damaged_findings.k:13:16: warning [I012W]
// AGAIN-NOT: I012W
