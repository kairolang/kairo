// A bound's static method is a value: a generic body names it with no type
// around it, as an arm of an `if`, in a comparison, in a cast, as an argument of
// a C++ template. The interface's witness serves an `eval(maybe)` requirement
// with an ordinary function, not a template, so its name alone has a type

ffi "c++" import "inputs/eval_maybe_witness/call.hh"

pub struct Mass {
    pub var n: i32
}

pub interface Make {
    eval(maybe) static fn make(n: i32) -> Mass
}

pub struct Unit {
    pub var l: i32 = 3
}

extend Unit impl Make {
    pub eval(maybe) static fn make(n: i32) -> Mass = Mass { n: n }
}

/// A plain method
pub struct Other {
    pub var l: i32 = 3
}

extend Other impl Make {
    pub static fn make(n: i32) -> Mass = Mass { n: n + 10 }
}

/// Met by structure, over a body that is a template's
pub struct <T> Crate {
    pub var v: T
}

extend <T> Crate<T> {
    pub eval(maybe) static fn make(n: i32) -> Mass = Mass { n: n + 20 }
}

fn other(n: i32) -> Mass = Mass { n: n + 100 }

fn <T impl Make> one_arm(c: bool) -> i32 {
    var a: fn(i32) -> Mass = if (c) => T::make else => other
    return a(1).n
}

fn <T impl Make> both_arms(c: bool) -> i32 {
    var a = if (c) => T::make else => T::make
    return a(1).n
}

fn <T impl Make> raw_arm(c: bool) -> i32 {
    var a: unsafe fn(i32) -> Mass = if (c) => T::make else => other
    return (unsafe a(1)).n
}

fn <T impl Make> same() -> bool {
    var a: unsafe fn(i32) -> Mass = T::make
    return a == T::make
}

fn <T impl Make> through_cast() -> i32 {
    var a = T::make as unsafe fn(i32) -> Mass
    return (unsafe a(1)).n
}

fn <T impl Make> through_cxx() -> i32 = call_mk(T::make, 1) + call_ptr(
    T::make,
    1,
)

fn <T impl Make> all(want: i32) -> bool {
    return one_arm<T>(true) == want
        && one_arm<T>(false) == 101
        && both_arms<T>(false) == want
        && raw_arm<T>(true) == want
        && same<T>()
        && through_cast<T>() == want
        && through_cxx<T>() == want * 2
}

fn main() -> i32 {
    return if (all<Unit>(1) && all<Other>(11) && all<Crate<i32>>(21)) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.20.exe %t.23.exe
// RUN: %kairo --cxx-std=c++20 %s -o %t.20.exe
// RUN: %t.20.exe
// RUN: %kairo --cxx-std=c++23 %s -o %t.23.exe
// RUN: %t.23.exe
