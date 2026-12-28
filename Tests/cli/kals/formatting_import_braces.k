// Formatting in the editor decides what a braced import means as kfmt does for
// the file itself: the braces of `import a::{b}` stay when `a::b` is a module
// beside the file, under a `-I` root of the project or by a pin, and go when
// there is none. A buffer never saved stands for no file. A refused buffer is
// reported without the name of the copy that was formatted. Driven by
// inputs/formatting_import_braces.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kfmt
// RUN: rm -rf %t.d
// RUN: python3 %S/inputs/formatting_import_braces.py %lsp_dev %kals %t.d | %FileCheck %s
// CHECK:      beside the file: import a::{b}
// CHECK-NEXT: no such module: import a::c
// CHECK-NEXT: under the project's -I root: import dep::{e}
// CHECK-NEXT: under an entry's -I root: import far::{g}
// CHECK-NEXT: by a pin: import a::{p}
// CHECK-NEXT: range: import a::{b}
// CHECK-NEXT: never saved: import a::b
// CHECK-NEXT: a refusal: True True
// CHECK-NEXT: it names no scratch file: True
