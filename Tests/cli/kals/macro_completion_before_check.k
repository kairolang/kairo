// A macro's name completed before an invocation that is there (`mbc_|!()`)
// offers the file's macros and those it imports whether or not the file's
// first check has landed. The compiler answers from a copy of the buffer
// where the cursor's marker stands for the whole invocation: an invocation
// of the marker is an unknown macro, and that run has no table of the file.
// With `()` and `{}` arguments, over several lines, arguments that do not
// parse, none at all, and at file level. Driven by
// inputs/macro_completion_before_check.py over scripted LSP sessions in
// which no check of the file ever starts.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/macro_completion_before_check.py %lsp_dev %kals | %FileCheck %s
// CHECK: call answered by: ['run'] checked: no
// CHECK-NEXT: call macros: ['mbc_deep!', 'mbc_own!']
// CHECK-NEXT: call functions: yes
// CHECK-NEXT: call inserts: mbc_own! over the !: yes
// CHECK-NEXT: call clean shutdown: yes
// CHECK-NEXT: nested answered by: ['run'] checked: no
// CHECK-NEXT: nested macros: ['mbc_deep!', 'mbc_own!']
// CHECK-NEXT: nested functions: yes
// CHECK-NEXT: nested inserts: mbc_own! over the !: yes
// CHECK-NEXT: nested clean shutdown: yes
// CHECK-NEXT: lines answered by: ['run'] checked: no
// CHECK-NEXT: lines macros: ['mbc_deep!', 'mbc_own!']
// CHECK-NEXT: lines functions: yes
// CHECK-NEXT: lines inserts: mbc_own! over the !: yes
// CHECK-NEXT: lines clean shutdown: yes
// CHECK-NEXT: no arguments answered by: ['run'] checked: no
// CHECK-NEXT: no arguments macros: ['mbc_deep!', 'mbc_own!']
// CHECK-NEXT: no arguments functions: yes
// CHECK-NEXT: no arguments inserts: mbc_own! over the !: yes
// CHECK-NEXT: no arguments clean shutdown: yes
// CHECK-NEXT: file level answered by: ['run'] checked: no
// CHECK-NEXT: file level macros: ['mbc_deep!', 'mbc_own!']
// CHECK-NEXT: file level functions: yes
// CHECK-NEXT: file level inserts: mbc_own! over the !: yes
// CHECK-NEXT: file level clean shutdown: yes
