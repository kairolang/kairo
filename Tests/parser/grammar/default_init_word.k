// `default` is the whole initializer of a variable or a field, or a syntax
// error: it is no expression, so nothing takes it as an operand, an argument,
// a returned or an assigned value

fn take(n: i32) { }

fn param(n: i32 = default) { }

fn uses() -> i32 {
    var a: i32 = (default)
    var c: i32 = 1 + default
    var (d, e) = default
    a = default
    take(default)
    return default
}

struct Pair {
    var x: i32 = -default
}

fn header() {
    if var x: i32 = default { }
    for x in default { }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: default_init_word.k:7:19: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:10:19: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:11:22: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:12:18: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:13:9: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:14:10: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:15:12: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:19:19: error [S052E]: expected expression, found 'default'
// CHECK: default_init_word.k:23:8: error [S052E]: expected expression, found 'var'
// CHECK: default_init_word.k:24:14: error [S052E]: expected expression, found 'default'
