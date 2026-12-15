// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A call in a class field's initializer is code outside every function, but
// no global: the message names the field.

@target("avx")
fn init_value() -> i32 { return 1 }

struct Holder {
    // CHECK: field_initializer_who.k:[[@LINE+2]]:18: error [SC433E]: 'init_value' needs target feature 'avx', which a field's initializer is not built with, and an implicit call cannot be marked 'unsafe'
    // CHECK: field_initializer_who.k:[[@LINE+1]]:18: note [I900N]: call a named function inside 'unsafe' from a function instead
    var v: i32 = init_value()
}

fn main() -> i32 { return 0 }
