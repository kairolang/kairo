// An imported function that also calls a member of a C++ template keeps what it
// keeps: a view of a temporary it stores is an error, one it only reads is not
import self::lib::{
    Kept,
    counted,
    mk,
    remember,
    remember_through,
}

fn main() -> i32 {
    remember(mk().trim())
    remember_through(mk().trim())
    var a = Kept(mk().trim())
    a.set(mk().trim())
    var n = counted(mk().trim())
    return (a.s.size() + n) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: main.k:12:14: error [SC484E]: a string view that borrows a temporary is stored by 'remember' past the call, but the temporary is destroyed at the end of the statement
// CHECK: main.k:13:22: error [SC484E]: a string view that borrows a temporary is stored by 'remember_through' past the call, but the temporary is destroyed at the end of the statement
// CHECK: main.k:14:13: error [SC484E]: a 'Kept' that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK: main.k:15:11: error [SC484E]: a string view that borrows a temporary is stored by 'set' past the call, but the temporary is destroyed at the end of the statement
