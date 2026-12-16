// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Baseline code destroys, copies and moves a value of a type from a file
// with a `@set_file_target` line wherever it holds one, not only in a local
// or a parameter: a field of its own record (the record's lifecycle code),
// a global (destroyed at exit) and a call's result it reads from or drops
// (a temporary). Each is an implicit call into the type's file. A pointer
// field, a plain record field and a value passed on whole are fine.

import self::lib

@target("avx2")
fn mk() -> lib::Res { return lib::Res(1) }

@target("avx2")
fn mkd() -> lib::Dup { return lib::Dup(1) }

class Holder {
    // CHECK: held_values.k:[[@LINE+3]]:5: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'Holder' is not built with, and an implicit call cannot be marked 'unsafe'
    // CHECK: lib.k:{{[0-9]+}}:5: note [I900N]: built with 'avx2' here
    // CHECK: held_values.k:[[@LINE+1]]:5: note [I900N]: hold a pointer instead, or declare the type in a file without '@set_file_target'
    var r: lib::Res

    fn Holder(self) { self.r = unsafe mk() }
}

class DupHolder {
    // CHECK: held_values.k:[[@LINE+1]]:5: error [SC433E]: the '@copy' constructor of 'Dup' needs target feature 'avx2', which 'DupHolder' is not built with, and an implicit call cannot be marked 'unsafe'
    var d: lib::Dup

    fn DupHolder(self) { self.d = unsafe mkd() }
}

class Fine {
    var p: *lib::Res?
    var q: lib::Plain = lib::Plain { x: 1 }
}

// CHECK: held_values.k:[[@LINE+3]]:1: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which the code that destroys a global is not built with, and an implicit call cannot be marked 'unsafe'
// CHECK: held_values.k:[[@LINE+2]]:1: note [I900N]: hold a pointer instead, or declare the type in a file without '@set_file_target'
// CHECK: held_values.k:[[@LINE+1]]:26: error [SC433E]: 'mk' needs target feature 'avx2', which a global's initializer is not built with, and an implicit call cannot be marked 'unsafe'
var g: lib::Res = unsafe mk()

fn temp() -> i32 {
    // CHECK: held_values.k:[[@LINE+3]]:12: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'temp' is not built with, and an implicit call cannot be marked 'unsafe'
    // CHECK: lib.k:{{[0-9]+}}:5: note [I900N]: built with 'avx2' here
    // CHECK: held_values.k:[[@LINE+1]]:12: note [I900N]: add '@target("avx2")' to 'temp', or call a named function inside 'unsafe'
    unsafe mk()
    // CHECK: held_values.k:[[@LINE+1]]:19: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'temp' is not built with, and an implicit call cannot be marked 'unsafe'
    return unsafe mk().n
}

fn passed_on() -> i32 {
    return unsafe lib::keep(mk())
}

@target("avx2")
fn hot() -> i32 {
    mk()
    return mk().n
}

fn main() -> i32 { return 0 }
