// RUN: { %kairo %s --type-check-only --target s390x-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
// REQUIRES: sysroot-s390x-linux-musl
//
// On s390x the alignment of a lane vector follows the `vector` feature. A
// file whose `@set_file_target` line adds it uses lane vectors in its own
// locals freely: a local is the file's own, at the file's level on both
// sides. Only a declaration another file shares is held to the layout rule.

@set_file_target("vector")

pub fn any_equal(x: u8) -> bool {
    const s = __builtin_simd_splat<__builtin_u8x16>(x)
    const w = __builtin_simd_splat<__builtin_u8x32>(x)
    return __builtin_simd_any(s == s) || __builtin_simd_any(w == w)
}
