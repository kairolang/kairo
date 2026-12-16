// A static eval constant in a computed value keeps the generic arguments
// written on the path before it, as an eval call does: `Box<i64>::K` is
// the K of Box<i64>, and `Box<i64>::K` and `Box<i16>::K` are two different
// lengths. The same holds through an alias of an instance (`B4::K`),
// through a generic alias (`BB<i16>::K`, `BB<i64>::sz()`), and for
// `Box<T>::K` in a generic body (one length per instance). A generic
// alias heads an ordinary call path the same way (`BB<i64>::sz()`). `sz`
// reads a nullable, which Sema does not compute: its call stays a call.

class <T> Box {
    eval K: usize = sizeof(T)

    eval static fn sz() -> usize {
        var m: usize? = sizeof(T)
        return m ?? 0
    }
}

type B4 = Box<i32>

type <U> BB = Box<U>

fn <T> last_of() -> i32 {
    var a: [i32; Box<T>::K]
    a[Box<T>::K - 1] = 5
    return a[Box<T>::K - 1]
}

fn main() -> i32 {
    var a: [i32; Box<i64>::K]   = [1, 2, 3, 4, 5, 6, 7, 8]
    var b: [i32; Box<i16>::K]   = [1, 2]
    var c: [i32; B4::K]         = [1, 2, 3, 4]
    var d: [i32; BB<i64>::sz()] = [1, 2, 3, 4, 5, 6, 7, 8]
    var e: [i32; BB<i16>::K]    = [1, 2]
    var h                       = BB<i64>::sz() as i32
    return a[7] + b[1] + c[3] + d[7] + e[1] + h + last_of<i16>() + last_of<i64>() - 42
    // 8 + 2 + 4 + 8 + 2 + 8 + 5 + 5 == 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-LABEL: CODEGEN C++: {{.*}}qualified_generic_member_extent.k
// IR-DAG:  ::qualified_generic_member_extent::Box<{{[^>]*}}>::K]
// IR-DAG:  ::qualified_generic_member_extent::Box<{{[^>]*}}>::sz()]

// No static member is spelled through the bare class template.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE-NOT:  ::qualified_generic_member_extent::Box::K
// BARE-NOT:  ::qualified_generic_member_extent::Box::sz()

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
