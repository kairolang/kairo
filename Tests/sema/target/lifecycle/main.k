// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A type declared in a file with a `@set_file_target` line has its
// destructor and its `@copy` and `@move` constructors built with the line's
// features. Code without them that holds such a value destroys, copies or
// moves it with an implicit call, which cannot be marked `unsafe`.
// A pointer to it, and a plain record with no code of its
// own, are fine.

import self::lib

// CHECK: main.k:[[@LINE+2]]:13: error [SC001E]: the destructor of 'Res' needs target feature 'avx2', which 'by_value' is not built with, and an implicit call cannot be marked 'unsafe'
// CHECK: lib.k:{{[0-9]+}}:5: note [I900N]: built with 'avx2' here
fn by_value(r: lib::Res) -> i32 { return 0 }

fn by_pointer(r: *lib::Res) -> i32 { return r->n }

// CHECK: main.k:[[@LINE+1]]:11: error [SC001E]: the '@copy' constructor of 'Dup' needs target feature 'avx2', which 'copied' is not built with, and an implicit call cannot be marked 'unsafe'
fn copied(d: lib::Dup) -> i32 { return d.n }

fn plain(p: lib::Plain) -> i32 { return p.x }

@target("avx2")
fn hot(r: lib::Res) -> i32 { return r.n }

fn main() -> i32 {
    unsafe {
        // CHECK: main.k:[[@LINE+2]]:9: error [SC001E]: the destructor of 'Res' needs target feature 'avx2', which 'main' is not built with, and an implicit call cannot be marked 'unsafe'
        // CHECK: main.k:[[@LINE+1]]:17: error [SC001E]: the constructor of 'Res' needs target feature 'avx2', which 'main' is not built with, and an implicit call cannot be marked 'unsafe'
        var r = lib::Res(1)
    }

    return plain(lib::Plain { x: 1 })
}
