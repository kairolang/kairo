// A file outside every search directory takes its stem as its namespace: the
// name up to the extension, so two files that differ after an inner dot do not
// share one, and a dotfile keeps its name.

fn helper() -> i32 {
    return 1
}

pub fn one() -> i32 {
    return helper()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.cwd && mkdir -p %t.d %t.cwd
// RUN: cp %s %t.d/foo.v1.k
// RUN: cp %s %t.d/.dot.k
// RUN: printf 'fn helper() -> i32 { return 2 }\nfn main() -> i32 { return helper() - 2 }\n' > %t.d/foo.v2.k
// RUN: cd %t.cwd && %kairo %t.d/foo.v1.k %t.d/foo.v2.k -o %t.exe
// RUN: %t.exe
// RUN: cd %t.cwd && %kairo -c %t.d/.dot.k --print-ir | %FileCheck %s
// CHECK: namespace _dot {
