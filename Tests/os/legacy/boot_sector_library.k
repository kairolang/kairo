// A boot sector has no room for the builtin library and runs no
// constructors, so a build that still links it is refused, with
// --freestanding or not. The bare flags make the same program fit.

fn main() -> i32 {
    return 0
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// LIB: error [U039E]: --image=boot-sector cannot hold the builtin library
// LIB: note [U039N]: add --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs
// LIB-NOT: error

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.img
// RUN: { %kairo %s --target=i686-unknown-none-code16 --freestanding -Oz --image=boot-sector -o %t.img 2>&1 || true; } | %FileCheck %s --check-prefix=LIB
// RUN: { %kairo %s --target=i686-unknown-none-code16 -Oz --image=boot-sector -o %t.img 2>&1 || true; } | %FileCheck %s --check-prefix=LIB
// RUN: test ! -e %t.img
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.img
// RUN: test -s %t.img
