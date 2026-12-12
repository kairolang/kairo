// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
// REQUIRES: host-x86_64
//
// An SSE vector type imports as its lane type, and TypeExport has a clang
// type to spell it back as.
// So `vector<__m128i>` fills -- `v[0]` is not SC063E against a
// `size_type` no argument converts to, `v.size()` has an integer type --
// and `std::move(v)` of one deduces, instead of typing as
// `__libcpp_remove_reference_t<_Tp>&&` that no `__m128i&&` parameter takes.
// The clang type the opaque came from is what it exports as.

ffi "c++" import "vector_type_template_arg.h"
ffi "c++" import "vector"
ffi "c++" import "utility"

fn in_vector(p: unsafe *const __m128i) -> i32 {
    var v: cxx::std::vector<__m128i>
    v.push_back(_mm_loadu_si128(unsafe (p as unsafe *const __m128i_u)))
    v.push_back(vt_make())
    var n: usize = v.size()
    var w = v[0]
    var last = v[n - 1]
    return _mm_movemask_epi8(_mm_cmpeq_epi8(w, last)) + vt_use(v.back())
}

fn moved() -> i32 {
    var a = vt_make()
    var r = vt_take_rr(cxx::std::move(a))
    var b = vt_make()
    var s = vt_take(cxx::std::move(b))
    return (r & 1) + (s & 2) + vt_use(vt_make())
}

// Every byte of vt_make() is 0x41: equal lanes compare all-ones (0xFFFF
// movemask, +4) and its own movemask is 0 through each move (+3).
fn main() -> i32 {
    var w = vt_make()
    var n = 0
    if in_vector(unsafe &w) == 65535 { n += 4 }
    if moved() == 0 { n += 3 }
    return n
}

// DIAG-NOT: error [
