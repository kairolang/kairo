// A known --mllvm option given a value it rejects fails the clang backend's
// startup like an unknown option does: the run stops at I006F after the cause,
// with no R020E for the builtins that were never declared.

fn main() -> i32 {
    return 0
}

@crash_handler
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --mllvm=-unroll-threshold=notanumber 2>&1 || true; } | %FileCheck %s --check-prefix=VALUE
// VALUE: for the --unroll-threshold option: 'notanumber' value invalid for uint argument!
// VALUE-NOT: R020E
// VALUE: fatal [I006F]: the clang backend failed to start (the error above says why)
// VALUE-NOT: R020E
