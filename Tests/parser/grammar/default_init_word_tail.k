// `= default` is the whole initializer. A token on the same line that would
// continue an expression is one error at that token, and the declaration after
// it is still read

fn side() -> i32 {
    return 7
}

var g0: i32 = default + 1
var g1: i32 = default - 1
var g2: i32 = default .x
var g3: i32 = default ()
var g4: i32 = default (side())
var g5: i32 = default [0]
var g6: i32 = default ::x
var g7: i32 = default { }
var g8: i32 = default default
var g9: i32 = default ? 1
var g10: i32 = default ++
var g11: i32 = default as i64

struct S {
    var f0: i32 = default + 1
    var f1: i32 = default - 1
    var f2: i32 = default .x
    var f3: i32 = default ()
    var f4: i32 = default (side())
    var f5: i32 = default [0]
    var f6: i32 = default ::x
    var f7: i32 = default { }
    var f8: i32 = default default
    var f9: i32 = default ? 1
    var f10: i32 = default ++
    var f11: i32 = default as i64
}

fn locals() {
    var a0: i32 = default + 1
    var a1: i32 = default - 1
    var a2: i32 = default .x
    var a3: i32 = default ()
    var a4: i32 = default (side())
    var a5: i32 = default [0]
    var a6: i32 = default ::x
    var a7: i32 = default { }
    var a8: i32 = default default
    var a9: i32 = default ? 1
    var a10: i32 = default ++
    var a11: i32 = default as i64
}

fn headers() {
    for var i: i32 = default + 1; i < 3; ++i { }
    for var i: i32 = default - 1; i < 3; ++i { }
    for var i: i32 = default .x; i < 3; ++i { }
    for var i: i32 = default (); i < 3; ++i { }
    for var i: i32 = default (side()); i < 3; ++i { }
    for var i: i32 = default [0]; i < 3; ++i { }
    for var i: i32 = default ::x; i < 3; ++i { }
    for var i: i32 = default { }; i < 3; ++i { }
    for var i: i32 = default default; i < 3; ++i { }
    for var i: i32 = default ? 1; i < 3; ++i { }
    for var i: i32 = default ++; i < 3; ++i { }
    for var i: i32 = default as i64; i < 3; ++i { }
}

fn over_lines() {
    var a: i32 = default(
        1
    )
    var b: i32 = default()
}

fn one_line() { var a: i32 = default + 1; var b: i32 = default.x }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: default_init_word_tail.k:9:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:10:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:11:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:12:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:13:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:14:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:15:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:16:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:17:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:18:23: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:19:24: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:20:24: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:23:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:24:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:25:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:26:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:27:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:28:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:29:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:30:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:31:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:32:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:33:28: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:34:28: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:38:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:39:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:40:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:41:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:42:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:43:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:44:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:45:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:46:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:47:27: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:48:28: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:49:28: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:53:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:54:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:55:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:56:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:57:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:58:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:59:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:60:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:61:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:62:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:63:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:64:30: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:68:25: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:71:25: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:74:38: error [S045E]: '= default' is the whole initializer; nothing can continue it
// CHECK: default_init_word_tail.k:74:63: error [S045E]: '= default' is the whole initializer; nothing can continue it
