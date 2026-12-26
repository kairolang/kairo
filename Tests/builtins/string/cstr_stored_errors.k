// The pointer a CString converts to lives as long as the CString: converting a
// temporary one into a variable, a field or a return value is an error,
// with the fix-it that binds it first. As an argument it is fine.

import std::c_char

struct Holder {
    var p: unsafe *const c_char
}

fn give(const s: string) -> unsafe *const c_char {
    return s.c_str()
}

fn main() -> i32 {
    var s                       = "abc"
    var p: unsafe *const c_char = s.c_str()
    var h                       = Holder { p: s.c_str() }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: cstr_stored_errors.k:12:12: error [SC491E]: the 'unsafe *const c_char' this temporary 'CString' converts to would outlive it; the temporary is destroyed at the end of the statement
// CHECK: cstr_stored_errors.k:17:35: error [SC491E]: the 'unsafe *const c_char' this temporary 'CString' converts to {{.*}}
// CHECK: cstr_stored_errors.k:18:47: error [SC491E]: the 'unsafe *const c_char' this temporary 'CString' converts to {{.*}}
