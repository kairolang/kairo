// `eval assert cond, "msg"` is the compile-time assertion; `assert static`
// is the same statement. Both work in a function body, at the top level of
// the root file (beside `fn main`, since an assertion is no statement of a
// script), at module scope and in a type body, and one file may mix them.
// The message is optional.

eval assert sizeof u8 == 1, "u8 is one byte"
assert static sizeof u16 == 2, "u16 is two bytes"
eval assert sizeof u32 == 4

module shapes {
    eval assert sizeof f32 == 4, "f32 is four bytes"

    pub struct Rect {
        pub var w: f32
        pub var h: f32
        eval assert sizeof Rect == 8, "Rect is two f32s"
        assert static sizeof Rect == 8
    }
}

eval LIMIT: i32 = 3

fn area(r: shapes::Rect) -> f32 {
    eval assert sizeof shapes::Rect == 8, "in a function"
    assert static LIMIT == 3, "the old spelling in a function"
    eval assert LIMIT > 0
    return r.w * r.h
}

fn main() -> i32 {
    var r = shapes::Rect{w: 2.0, h: 3.0}
    if area(r) != 6.0 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
