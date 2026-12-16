// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A value that holds a line-file type by value is destroyed, copied and
// moved with it: a `T?`, a list, a set's or a map's element, a tuple, a fixed
// array, a generic argument stored by value, and a record of the line's file
// with no lifecycle code of its own. A pointer, a slice, and a generic record
// that only points at it hold nothing of it.

import self::lib

struct <T> Box { var v: T }
struct <T> Ref { var p: *T? }
enum <T> Opt { Some { v: T }, None }

// CHECK: main.k:[[@LINE+3]]:13: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'nullable' is not built with, and an implicit call cannot be marked 'unsafe'
// CHECK: lib.k:{{[0-9]+}}:9: note [I900N]: built with 'avx2' here
// CHECK: main.k:[[@LINE+1]]:13: note [I900N]: add '@target("avx2")' to 'nullable', or call a named function inside 'unsafe'
fn nullable(r: lib::Res?) -> i32 { return 2 }

// CHECK: main.k:[[@LINE+1]]:9: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'list' is not built with
fn list(r: [lib::Res]) -> i32 { return 3 }

// CHECK: main.k:[[@LINE+1]]:8: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'map' is not built with
fn map(r: {i32: lib::Res}) -> i32 { return 3 }

// CHECK: main.k:[[@LINE+1]]:10: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'tuple' is not built with
fn tuple(r: (i32, lib::Res)) -> i32 { return 4 }

// CHECK: main.k:[[@LINE+1]]:10: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'array' is not built with
fn array(const r: [lib::Res; 2]) -> i32 { return 5 }

// CHECK: main.k:[[@LINE+1]]:12: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'generic' is not built with
fn generic(r: Box<lib::Res>) -> i32 { return 6 }

// CHECK: main.k:[[@LINE+1]]:8: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'adt' is not built with
fn adt(r: Opt<lib::Res>) -> i32 { return 6 }

// CHECK: main.k:[[@LINE+1]]:9: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'deep' is not built with
fn deep(r: [(i32, Box<lib::Res?>)]) -> i32 { return 7 }

// CHECK: main.k:[[@LINE+1]]:11: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'holder' is not built with
fn holder(r: lib::Holder) -> i32 { return 8 }

// CHECK: main.k:[[@LINE+1]]:18: error [SC433E]: the destructor of 'Own' needs target feature 'avx2', which 'generic_class' is not built with
fn generic_class(r: lib::Own<i32>) -> i32 { return 9 }

class Mine {
    // CHECK: main.k:[[@LINE+2]]:5: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'Mine' is not built with
    // CHECK: main.k:[[@LINE+1]]:5: note [I900N]: hold a pointer instead, or declare the type in a file without '@set_file_target'
    var r: [lib::Res]
}

// its field is the error, once
fn mine(m: Mine) -> i32 { return 1 }

@target("avx2")
fn hot(r: lib::Res?, l: [lib::Res]) -> i32 {
    // a static outlives the call: the code that destroys it is the file's
    // CHECK: main.k:[[@LINE+2]]:5: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which the code that destroys a static is not built with
    // CHECK: main.k:[[@LINE+1]]:5: note [I900N]: hold a pointer instead, or declare the type in a file without '@set_file_target'
    static s: [lib::Res] = []
    return 1
}

fn fine(a: *lib::Res?,
        b: [lib::Plain],
        c: [*lib::Res?],
        d: Ref<lib::Res>,
        e: (i32, *lib::Res)) -> i32 {
    return 0
}

fn main() -> i32 {
    // CHECK: main.k:[[@LINE+1]]:5: error [SC433E]: the destructor of 'Res' needs target feature 'avx2', which 'main' is not built with
    var l: [lib::Res] = []
    return 0
}
