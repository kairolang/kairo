// RUN: %if sysroot-s390x-linux-musl %{ { %kairo %s --type-check-only --target s390x-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=S390 --implicit-check-not=error %}
// RUN: %if sysroot-powerpc-linux-musl %{ { %kairo %s --type-check-only --target powerpc-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=PPC32 --implicit-check-not=error %}
// RUN: %if sysroot-powerpc64-linux-musl %{ { %kairo %s --type-check-only --target powerpc64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=PPC64 --implicit-check-not=error --allow-empty %}
//
// A 128-bit lane vector passes by value between two functions of one file
// only when both have the feature its by-value form depends on: `vector` on
// s390x, `altivec` on 32-bit PowerPC. On 64-bit PowerPC the baseline level
// has `altivec` already, so the same two functions agree.

eval if defined!(__s390x__) {
    @target("vector")
    fn vx(a: __builtin_f32x4) -> f32 { return a[0] }

    fn from_base(a: __builtin_f32x4) -> f32 {
        // S390: lanes_cross.k:[[@LINE+1]]:23: error [SC436E]: '__builtin_f32x4' is passed by value between 'vx' (built with 'vector') and 'from_base' (built without)
        return unsafe vx(a)
    }
}

eval if defined!(__powerpc__) && !defined!(__powerpc64__) {
    @target("altivec")
    fn av(a: __builtin_f32x4) -> f32 { return a[0] }

    fn from_base(a: __builtin_f32x4) -> f32 {
        // PPC32: lanes_cross.k:[[@LINE+1]]:23: error [SC436E]: '__builtin_f32x4' is passed by value between 'av' (built with 'altivec') and 'from_base' (built without)
        return unsafe av(a)
    }
}

eval if defined!(__powerpc64__) {
    @target("altivec")
    fn av(a: __builtin_f32x4) -> f32 { return a[0] }

    fn from_base(a: __builtin_f32x4) -> f32 {
        // PPC64-NOT: error
        return unsafe av(a)
    }
}

fn main() -> i32 { return 0 }
