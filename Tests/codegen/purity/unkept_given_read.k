// A const function may not read the memory that a reference from another
// function names. That is an error in a function that promised `const` or
// `@pure`, and so is the call of an unpromised function that does it.

ffi "c++" import "inputs/unkept/cells.hh"

import self::inputs::unkept::given_read::*

@no_inline
fn written(x: i32) const -> i32 {
    return at(x)
}

@no_inline
fn through_plain(x: i32) const -> i32 {
    return plain(x)
}

struct Cells {
    var p: *i32

    @pure
    fn op [] (const self, i: i32) -> *i32 {
        return self.p
    }
}

@no_inline
fn by_operator(c: Cells) const -> i32 {
    return c[0]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_given_read.k:11:{{[0-9]+}}: error [SC200E]: 'written' is const, so it cannot read through a reference another function gives
// CHECK: unkept_given_read.k:16:{{[0-9]+}}: error [SC200E]: 'through_plain' is const, so it cannot call 'plain'
// CHECK: unkept_given_read.k:30:{{[0-9]+}}: error [SC200E]: 'by_operator' is const, so it cannot call 'op []'
