// A pointer an `@implicit op as` makes from a temporary whose type has a
// destructor points into an object that dies at the end of the statement.
// Stored, it would dangle: a variable's initializer, an assignment (a field
// store too), a return, a field value and a field default are errors. As an
// argument it is fine, and so is the pointer of a named value or of a
// temporary whose type has no destructor. The note names the 'op as' and
// says how to bind the temporary. Where the statement is known and starts
// its line, a fix-it inserts `var tmp = <operand>` above it and converts
// `tmp`; the name skips any word the function's text already has, comments
// included, which is why the checks below spell it t{{m}}p. A field value or
// default, and a statement after other code on its line, get the note only.

import builtin::ctypes::c_char

// The shape of the library's CStr: owns its bytes, freed by its destructor.
class CStr {
    var s: string

    fn CStr(self, const t: string) {
        self.s = t.copy()
    }

    @implicit fn op as (self) -> unsafe *const c_char {
        return unsafe (self.s.c_ptr() as unsafe *const c_char)
    }
}

// No destructor: the pointer is into static bytes, not into the value.
struct Plain {
    var p: unsafe *const c_char

    @implicit fn op as (const self) -> unsafe *const c_char {
        return self.p
    }
}

struct Holder {
    var p: unsafe *const c_char
}

class Defaulted {
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+1]]:35: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to would outlive it; the temporary is destroyed at the end of the statement
    var p: unsafe *const c_char = mk()
}

fn mk() -> CStr {
    return CStr("abc")
}

fn take(p: unsafe *const c_char) -> bool {
    return p != &null
}

fn esc() -> unsafe *const c_char {
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+9]]:12: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to would outlive it; the temporary is destroyed at the end of the statement
    // NOTE: temp_conv_pointer_errors.k:[[@LINE+8]]:12: error [SC491E]
    // NOTE-NEXT: fix-it:"{{.*}}temp_conv_pointer_errors.k":{[[@LINE+7]]:5-[[@LINE+7]]:5}:"var t{{m}}p = mk()\n    "
    // NOTE-NEXT: fix-it:"{{.*}}temp_conv_pointer_errors.k":{[[@LINE+6]]:12-[[@LINE+6]]:{{[0-9]+}}}:"t{{m}}p"
    // NOTE-NEXT: temp_conv_pointer_errors.k:{{[0-9]+}}:{{[0-9]+}}: note{{.*}}: 'CStr' converts through this 'op as'
    // NOTE-NEXT: note{{.*}}: bind the temporary to a 'var' first and convert that; the pointer stays valid while the 'var' lives
    //
    // the statement does not start its line: no fix-it
    // INLINE: temp_conv_pointer_errors.k:[[@LINE+8]]:20: error [SC491E]
    return mk()
}

fn esc_inline(ok: bool) -> unsafe *const c_char {
    // INLINE-NOT: fix-it
    // INLINE: note{{.*}}: bind the temporary to a 'var' first
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+1]]:20: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to {{.*}}
    if ok { return mk() }
    var c = mk()
    return c
}

fn esc_named() -> unsafe *const c_char {
    var tmp = 1
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+3]]:12: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to {{.*}}
    // NAMED: temp_conv_pointer_errors.k:[[@LINE+2]]:12: error [SC491E]
    // NAMED-NEXT: fix-it:"{{.*}}":{[[@LINE+1]]:5-[[@LINE+1]]:5}:"var t{{m}}p2 = mk()\n    "
    return mk()
}

fn main() {
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+4]]:35: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to {{.*}}
    // VAR: temp_conv_pointer_errors.k:[[@LINE+3]]:35: error [SC491E]
    // VAR-NEXT: fix-it:"{{.*}}":{[[@LINE+2]]:5-[[@LINE+2]]:5}:"var t{{m}}p = mk()\n    "
    // VAR-NEXT: fix-it:"{{.*}}":{[[@LINE+1]]:35-[[@LINE+1]]:{{[0-9]+}}}:"t{{m}}p"
    var p: unsafe *const c_char = mk()
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+4]]:10: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to {{.*}}
    // ASSIGN: temp_conv_pointer_errors.k:[[@LINE+3]]:10: error [SC491E]
    // ASSIGN-NEXT: fix-it:"{{.*}}":{[[@LINE+2]]:5-[[@LINE+2]]:5}:"var t{{m}}p = mk()\n    "
    // ASSIGN-NEXT: fix-it:"{{.*}}":{[[@LINE+1]]:10-[[@LINE+1]]:{{[0-9]+}}}:"t{{m}}p"
    p = (mk())
    // the field value has no statement of its own: the note only
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+3]]:25: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to {{.*}}
    // FIELD: temp_conv_pointer_errors.k:[[@LINE+2]]:25: error [SC491E]
    // FIELD-NOT: fix-it
    var h = Holder { p: mk() }
    // FIELD: note{{.*}}: bind the temporary to a 'var' first
    // `h` is poisoned by its own error above, so the store goes through a clean holder
    var named = mk()
    var g     = Holder { p: named }
    // CHECK-DAG: temp_conv_pointer_errors.k:[[@LINE+4]]:11: error [SC491E]: the 'unsafe *const {{.*}}' this temporary 'CStr' converts to {{.*}}
    // STORE: temp_conv_pointer_errors.k:[[@LINE+3]]:11: error [SC491E]
    // STORE-NEXT: fix-it:"{{.*}}":{[[@LINE+2]]:5-[[@LINE+2]]:5}:"var t{{m}}p = mk()\n    "
    // STORE-NEXT: fix-it:"{{.*}}":{[[@LINE+1]]:11-[[@LINE+1]]:{{[0-9]+}}}:"t{{m}}p"
    g.p = mk()

    var ok                      = take(mk())
    var c                       = mk()
    var q: unsafe *const c_char = c
    h.p = c
    var r: unsafe *const c_char = Plain { p: q }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=NOTE
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=INLINE
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=NAMED
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=VAR
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=ASSIGN
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=FIELD
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=STORE
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: 8
