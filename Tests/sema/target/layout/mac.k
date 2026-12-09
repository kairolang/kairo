// RUN: %if sysroot-x86_64-macosx %{ { %kairo %s --type-check-only --target x86_64-apple-macosx --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=MAC --implicit-check-not=error %}
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
//
// On x86-64 macOS the alignment of a 256- or 512-bit lane vector follows the
// file's level. A declaration of a file with a `@set_file_target`
// line whose type mentions one (by value, behind a pointer, as a field) is
// usable here only when both levels agree on that alignment: the layout error
// names both files. A 128-bit vector's alignment is the same at every
// level, and on Linux no layout follows the level.

import self::lib_mac

// MAC: mac.k:[[@LINE+2]]:6: error [SC001E]: 'S' holds '__builtin_f32x8', whose alignment on this target depends on 'avx': 'lib_mac.k' is built with it and 'mac.k' without
// MAC: mac.k:[[@LINE+1]]:6: note [I900N]: share a '*f32' and a length, or build both files at one level
fn f(s: *lib_mac::S, n: *lib_mac::N, p: *__builtin_f32x8, q: *__builtin_f32x4) {
    // MAC: mac.k:[[@LINE+1]]:12: error [SC001E]: 'take' mentions '__builtin_f32x8', whose alignment on this target depends on 'avx': 'lib_mac.k' is built with it and 'mac.k' without
    unsafe lib_mac::take(p)
    unsafe lib_mac::take_narrow(q)
}
