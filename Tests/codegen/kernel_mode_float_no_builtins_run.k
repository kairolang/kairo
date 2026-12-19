// x86-64 --kernel-mode without the builtin library, linked with a C library:
// float compares, arithmetic and conversions call the soft-float helpers of
// the compiler's own runtime, not the sysroot's, which read SSE registers.

fn less(a: f64, b: f64) -> bool {
    return a < b
}

fn scaled(a: f64, b: f64) -> i32 {
    return (a * b) as i32
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    if !less(3.75, 4.0) || less(4.0, 3.75) {
        return 1
    }

    return if (scaled(1.5, 250.0) == 375) => (0) else => 2
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --no-builtins --no-oslib --no-syslib --no-stdlib --target=x86_64-linux-musl --kernel-mode -o %t.exe --cache-dir %t.d
// RUN: %t.exe
