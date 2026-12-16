// f80 limits exist only where the target's long double is x87. An arm guarded
// on the architecture names `f80::MAX` only where it is kept: the x86 arm is
// dead on aarch64 and no error, the aarch64 arm is dead on x86.

fn main() -> i32 {
    eval if defined!(__x86_64__) {
        var a = f80::MAX
    }

    eval if defined!(__aarch64__) {
        var b = f80::MIN
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target=aarch64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=ARM64 --implicit-check-not="error ["
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 | %FileCheck %s --check-prefix=SYSV --allow-empty
// ARM64: eval_if_untaken_f80_limit.k:11:17: error [P003E]: 'f80' is unavailable on 'aarch64-unknown-linux-gnu': its 'long double' is binary128, not x87
// SYSV-NOT: error
