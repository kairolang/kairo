// A borrowed view an `@implicit op as` makes from a temporary whose type has
// a destructor points into an object that dies at the end of the statement.
// Stored (var, return, assignment, field store) it is SC001E with a fix-it
// that binds the temporary first; an argument may take one. A slice of a
// temporary array is SC082E alone, never reported twice.

ffi "c++" import "string_view"

fn mk() -> string {
    return "abc".copy()
}

fn mk_vec() -> [i32] {
    return [1, 2, 3]
}

struct Holder {
    var v: cxx::std::string_view
}

fn take_view(v: cxx::std::string_view) -> bool {
    return v.size() > 0
}

fn esc() -> cxx::std::string_view {
    // CHECK-DAG: temp_conv_view_errors.k:[[@LINE+4]]:12: error [SC001E]: the 'basic_string_view<c_char, char_traits<c_char>>' this temporary 'string' converts to would outlive it; the temporary is destroyed at the end of the statement
    // NOTE: temp_conv_view_errors.k:[[@LINE+3]]:12: error [SC001E]
    // NOTE: note{{.*}}: 'string' converts through this 'op as'
    // NOTE-NEXT: note{{.*}}: bind the temporary to a 'var' first and convert that; the view stays valid while the 'var' lives
    return mk()
}

fn main() {
    // CHECK-DAG: temp_conv_view_errors.k:[[@LINE+4]]:36: error [SC001E]: the 'basic_string_view<c_char, char_traits<c_char>>' this temporary 'string' converts to {{.*}}
    // VAR: temp_conv_view_errors.k:[[@LINE+3]]:36: error [SC001E]
    // VAR-NEXT: fix-it:"{{.*}}":{[[@LINE+2]]:5-[[@LINE+2]]:5}:"var t{{m}}p = mk()\n    "
    // VAR-NEXT: fix-it:"{{.*}}":{[[@LINE+1]]:36-[[@LINE+1]]:{{[0-9]+}}}:"t{{m}}p"
    var v: cxx::std::string_view = mk()
    var held: string = "x".copy()
    var w: cxx::std::string_view = held
    // CHECK-DAG: temp_conv_view_errors.k:[[@LINE+3]]:9: error [SC001E]: the 'basic_string_view<c_char, char_traits<c_char>>' this temporary 'string' converts to {{.*}}
    // ASSIGN: temp_conv_view_errors.k:[[@LINE+2]]:9: error [SC001E]
    // ASSIGN-NEXT: fix-it:"{{.*}}":{[[@LINE+1]]:5-[[@LINE+1]]:5}:"var t{{m}}p = mk()\n    "
    w = mk()
    var h = Holder { v: w }
    // CHECK-DAG: temp_conv_view_errors.k:[[@LINE+1]]:11: error [SC001E]: the 'basic_string_view<c_char, char_traits<c_char>>' this temporary 'string' converts to {{.*}}
    h.v = mk()

    var ok = take_view(mk())

    // SC082E alone: the slice view of a temporary vector is not reported again
    // CHECK-DAG: temp_conv_view_errors.k:[[@LINE+1]]:27: error [SC082E]
    var s: [const i32;] = mk_vec()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=NOTE
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=VAR
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=ASSIGN
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: 5
