// RUN: %if sysroot-s390x-linux-musl %{ { %kairo %s --type-check-only --target s390x-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=Z --implicit-check-not=error %}
//
// On s390x the alignment of every lane vector follows the file's level:
// a 128-bit one too.

import self::lib_z

// Z: z.k:[[@LINE+1]]:6: error [SC001E]: 'S' holds '__builtin_f32x4', whose alignment on this target depends on 'vector': 'lib_z.k' is built with it and 'z.k' without
fn f(s: *lib_z::S, p: *__builtin_f32x4) {
    // Z: z.k:[[@LINE+1]]:12: error [SC001E]: 'take' mentions '__builtin_f32x4', whose alignment on this target depends on 'vector': 'lib_z.k' is built with it and 'z.k' without
    unsafe lib_z::take(p)
}
