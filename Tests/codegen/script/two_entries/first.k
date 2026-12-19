// Two files named on the command line that each write a file-scope `fn main`
// are two programs: an error naming both, at the second `main`, before the
// link runs. A script counts as a `main` too. A `main` in a file that
// only an import reaches is a function of its module and no entry, and so
// is one in a `module` block. Each file alone is a fine program, and
// compiling both without a link (`-c`, `--type-check-only`) is no error.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo %s %S/second.k -o %t.d/both --cache-dir %t.d/c1 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: {{error|warning}}
// DIAG:      second.k:3:4: error [SC499E]: two entry points in one program: 'second.k' defines 'main' and 'first.k' defines 'main'
// DIAG-NEXT: first.k:8:4: note [SC499N]: 'first.k' defines 'main' here
// DIAG-NOT: {{error|warning}}
// RUN: test ! -e %t.d/both
//
// A script after a main, and a main after a script.
// RUN: { %kairo %s %S/script.k -o %t.d/ms --cache-dir %t.d/c2 2>&1 || true; } | %FileCheck %s --check-prefix=MS
// MS:      script.k:5:1: error [SC499E]: two entry points in one program: 'script.k' runs top-level statements as 'main' and 'first.k' defines 'main'
// MS-NEXT: first.k:8:4: note [SC499N]: 'first.k' defines 'main' here
// RUN: { %kairo %S/script.k %s -o %t.d/sm --cache-dir %t.d/c3 2>&1 || true; } | %FileCheck %s --check-prefix=SM
// SM:      first.k:8:4: error [SC499E]: two entry points in one program: 'first.k' defines 'main' and 'script.k' runs top-level statements as 'main'
// SM-NEXT: script.k:5:1: note [SC499N]: 'script.k' is a script: its first top-level statement is here
// RUN: test ! -e %t.d/ms && test ! -e %t.d/sm
//
// Each file alone, and both without a link, are fine.
// RUN: %kairo %s -o %t.d/one --cache-dir %t.d/c4
// RUN: %t.d/one
// RUN: %kairo --type-check-only %s %S/second.k
//
// An imported file's `main` is only a function (imports_main.k).
// A `main` in a `module` block is `m::main`, and no entry (module_main.k).
// RUN: cd %S && { %kairo %S/imports_main.k %S/module_main.k -o %t.d/ok --cache-dir %t.d/c5 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: SC499
//
// kcc decides the root the same way: each `.k` on its command line.
// RUN: %if kcc %{ { %kcc %s %S/second.k -o %t.d/kboth 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG %}
