// f16 and bf16 need SSE2 on x86. Where a compile has none (--kernel-mode, a CPU
// older than the pentium 4) the spelling that names one is the error: the
// type, a literal's suffix, a limit. An `eval if` arm that is not taken names
// nothing. Two runs, a type's error stops the pass that reads values.

eval if defined!(VALUES) {
    fn values() -> f64 {
        var a = 1.5f16
        var b = 2bf16
        return f16::MAX
    }
} else {
    fn half(x: f16) { }

    fn brain() {
        var a: bf16 = 1.5
    }
}

fn main() -> i32 {
    return 0
}

// TYPES-NOT: error
// TYPES: half_float_no_sse2.k:13:16: error [P003E]: 'f16' needs SSE2, which this compile does not have
// P5: note [I900N]: the effective target is 'i686-{{.*}}linux-musl', compiled without SSE2
// P5: note [I900N]: {{.*}}build for a CPU that has SSE2 (--mcpu=pentium4 or later)
// KERN: note [I900N]: the effective target is 'x86_64-{{.*}}linux-musl', compiled without SSE2: --kernel-mode turns it off
// KERN: note [I900N]: {{.*}}build without --kernel-mode
// TYPES: half_float_no_sse2.k:16:16: error [P003E]: 'bf16' needs SSE2
// VALUES-NOT: error
// VALUES: half_float_no_sse2.k:8:17: error [P003E]: 'f16' needs SSE2
// VALUES: half_float_no_sse2.k:9:17: error [P003E]: 'bf16' needs SSE2
// VALUES: half_float_no_sse2.k:10:16: error [P003E]: 'f16' needs SSE2
// HAVE-NOT: P003E

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux || (sysroot-x86_64-linux-musl && sysroot-i686-linux-musl)
// RUN: { %kairo %s --type-check-only --target=i686-linux-musl --mcpu=pentium 2>&1 || true; } | %FileCheck %s --check-prefixes=TYPES,P5
// RUN: { %kairo %s --type-check-only --target=x86_64-linux-musl --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefixes=TYPES,KERN
// RUN: { %kairo %s --type-check-only --target=i686-linux-musl --mcpu=pentium -DVALUES 2>&1 || true; } | %FileCheck %s --check-prefix=VALUES
// RUN: %kairo %s --type-check-only --target=i686-linux-musl 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
// RUN: %kairo %s --type-check-only --target=i686-linux-musl -DVALUES 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
