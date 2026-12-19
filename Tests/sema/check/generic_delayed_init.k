// A generic body is judged by its bounds, once. `var t: T` with no initializer
// where no bound of T declares a constructor taking no arguments is delayed
// initialization: the declaration is accepted, a use on a path that has not
// assigned it is SC179E, and a local nothing assigns or names draws a
// warning. The instance an argument makes (`i32` here) is not asked.

fn <T> never_set(y: T) -> i32 {
    var t: T
    return 1
}

fn <T> read_first(y: T) -> T {
    var t: T
    return t
}

fn <T> set_then_read(y: T) -> T {
    var t: T
    t = y
    return t
}

fn <T> branchy(y: T, c: bool) -> T {
    var t: T
    if c {
        t = y
    }

    return t
}

fn main() -> i32 {
    var a = never_set(5)
    var b = never_set<i32>(5)
    var c = read_first(5)
    var d = read_first<i32>(5)
    var e = set_then_read(5)
    var f = set_then_read<i32>(5)
    var g = branchy(5, true)
    var h = branchy<i32>(5, true)
    return a + b + c + d + e + f + g + h
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_delayed_init.k:8:9: warning [SC001W]: 't' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_delayed_init.k:14:12: error [SC179E]: 't' is used before it is initialized
// CHECK: generic_delayed_init.k:13:9: note [SC179N]: 't' is declared here without an initializer, and no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: generic_delayed_init.k:29:12: error [SC179E]: 't' is used before it is initialized
// CHECK: generic_delayed_init.k:24:9: note [SC179N]: 't' is declared here without an initializer, and no bound of 'T' declares a constructor taking no arguments, so it has no default
