// sqrtf128 and fmaf128 called by name on glibc targets: x86_64 uses glibc's own,
// 32-bit ARM glibc has none, so the runtime's weak definitions must supply them.

// REQUIRES: clang, sysroot-armv7-linux-gnueabihf, sysroot-x86_64-linux-gnu
// RUN: rm -f %t.arm %t.x86
// RUN: %kairo %s --target=armv7-linux-gnueabihf -o %t.arm
// RUN: %kairo %s --target=x86_64-linux-gnu -o %t.x86

ffi "c" fn sqrtf128(x: f128) -> f128
ffi "c" fn fmaf128(a: f128, b: f128, c: f128) -> f128

fn main() -> i32 {
    var r = sqrtf128(2.0f128)
    var q = fmaf128(r, r, 1.0f128)
    if q > r {
        return 0
    }

    return 1
}
