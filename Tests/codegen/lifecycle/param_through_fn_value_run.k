// A by-value parameter that one path gives to a function value ends once where
// that path is not taken, whoever calls: a function of another file, an inline
// function, a generic one, a direct call.
import self::inputs::param_through_fn_value_lib::{
    M,
    cast_on_one_path,
    on_one_path,
    take,
}
import std::io

@no_inline
fn near(m: M, call: bool) {
    if call {
        var f = take
        f(m)
    }
}

inline fn from_inline(call: bool) {
    near(M(2), call)
}

fn <T> from_generic(call: bool, x: T) -> T {
    near(M(3), call)
    return x
}

fn main() -> i32 {
    on_one_path(M(1), false)
    io::println("| another file")
    from_inline(false)
    io::println("| inline caller")
    from_generic<i32>(false, 0)
    io::println("| generic caller")
    near(M(4), false)
    io::println("| direct")
    cast_on_one_path(M(5), false)
    io::println("| behind a cast to its own type")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: ~1 | another file
// CHECK-NEXT: ~2 | inline caller
// CHECK-NEXT: ~3 | generic caller
// CHECK-NEXT: ~4 | direct
// CHECK-NEXT: ~5 | behind a cast to its own type
