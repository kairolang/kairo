// RUN: %if sysroot-x86_64-macosx %{ { %kairo %s --type-check-only --target x86_64-apple-macosx --mcpu baseline 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error %}
//
// On x86-64 macOS a file with a `@set_file_target` line uses 256- and
// 512-bit lane vectors in its own locals and parameters freely: a local is
// the file's own, so its alignment is the file's level on both sides. Only
// a declaration another file shares is held to the layout rule (mac.k).

@set_file_target("arch=x86-64-v4")

pub fn any_equal(x: u8, p: unsafe *const u8) unsafe -> bool {
    const s = __builtin_simd_splat<__builtin_u8x32>(x)
    var   v: __builtin_u8x32
    unsafe __builtin_copy(unsafe (&v as unsafe *u8), p, 32)
    const m = v == s
    const w = __builtin_simd_splat<__builtin_u8x64>(x)
    return __builtin_simd_any(m) || __builtin_simd_any(w == w)
}

pub fn wide(v: *__builtin_f32x16) -> f32 {
    const t = *v
    return __builtin_simd_reduce_add(t)
}
