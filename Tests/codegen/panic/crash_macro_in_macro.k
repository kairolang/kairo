// `todo!` and `unreachable!` written inside a macro body crash the same
// as when written directly: the message on stderr, then SIGABRT (134),
// and the function ending in the macro needs no `return`. Once for a
// macro in this file, once for a pub macro imported from
// inputs/crash_macro_in_macro/lib.k.

macro fail!() { todo!("from a local macro") }

fn local(n: i32) -> i32 {
    if n > 0 {
        return n
    }

    fail!()
}

fn main() -> i32 {
    return local(1) + local(0)
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.imp.d %t.exe %t.imp.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=LOCAL --match-full-lines < %t.err
// RUN: cd %S/inputs/crash_macro_in_macro && %kairo app.k -o %t.imp.exe --cache-dir %t.imp.d
// RUN: %t.imp.exe 2> %t.imp.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=IMPORTED --match-full-lines < %t.imp.err
// LOCAL: from a local macro
// IMPORTED: from an imported macro
