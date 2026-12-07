// A bare-name completion the compiler answers (before a file's first
// analysis, or with the index path off) offers the macros the index path
// does: the file's own and those its macro imports bring in through a
// re-export, not a `priv` one nor one of a file it does not import. Driven
// by inputs/macro_completion_compiler_path.py over a scripted LSP session:
// a process before the first analysis (and a name typed before its `!`),
// the live worker after it, and a buffer with a top-level syntax error.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/macro_completion_compiler_path.py %lsp_dev %kals | %FileCheck %s
// CHECK: run answered by the compiler: yes
// CHECK-NEXT: run macros: ['mre_deep!', 'mre_own!']
// CHECK-NEXT: run builtin macro: yes
// CHECK-NEXT: run inserts: mre_own!()
// CHECK-NEXT: bang answered by the compiler: yes
// CHECK-NEXT: bang macros: ['mre_deep!', 'mre_own!']
// CHECK-NEXT: bang builtin macro: yes
// CHECK-NEXT: bang inserts: mre_own! to 9
// CHECK-NEXT: run clean shutdown: yes
// CHECK-NEXT: live settled: yes
// CHECK-NEXT: live answered by the compiler: yes
// CHECK-NEXT: live macros: ['mre_deep!', 'mre_own!']
// CHECK-NEXT: live builtin macro: yes
// CHECK-NEXT: live inserts: mre_own!()
// CHECK-NEXT: broken answered by the compiler: yes
// CHECK-NEXT: broken macros: ['mre_deep!', 'mre_own!']
// CHECK-NEXT: broken builtin macro: yes
// CHECK-NEXT: live clean shutdown: yes

// the live index worker is started by kals_child_spawn, which Windows does not have yet
// (Analyzer/kals_io.h): there kals answers by a process per request, `how: run`
// XFAIL: host-windows
