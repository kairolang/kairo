// An eval call in a computed value keeps the generic arguments written on
// the path before its callee: `Box<i64>::sz()` is computed by the static
// member of Box<i64>, and `Box<i64>::sz()` and `Box<i16>::sz()` are two
// different lengths. The same holds through an alias of an instance
// (`B4::sz()`), for `Box<T>::sz()` in a generic body (one length per
// instance), for a generic class named with a value argument that is an
// eval class's construction (`W<Cfg(4)>::get()`), and for a generic eval
// class's own construction as an argument (`width(Pick<i64>(2))`).

class <T> Box {
    eval static fn sz() -> usize {
        return sizeof(T)
    }
}

type B4 = Box<i32>

class Cfg {
    pub var n: usize
    eval fn Cfg(self, n: usize) {
        self.n = n
    }
}

class <eval C: Cfg> W {
    eval static fn get() -> usize {
        return C.n
    }
}

class <T> Pick {
    pub var n: usize
    eval fn Pick(self, n: usize) {
        self.n = n
    }
}

eval fn width(p: Pick<i64>) -> usize {
    return p.n * sizeof(i64)
}

eval fn narrow(p: Pick<i8>) -> usize {
    return p.n * sizeof(i8)
}

fn <T> last_of() -> i32 {
    var a: [i32; Box<T>::sz()]
    a[Box<T>::sz() - 1] = 5
    return a[Box<T>::sz() - 1]
}

fn main() -> i32 {
    var a: [i32; Box<i64>::sz()]      = [1, 2, 3, 4, 5, 6, 7, 8]
    var b: [i32; Box<i16>::sz()]      = [1, 2]
    var c: [i32; B4::sz()]            = [1, 2, 3, 4]
    var d: [i32; W<Cfg(3)>::get()]    = [1, 2, 3]
    var e: [i32; W<Cfg(5)>::get()]    = [1, 2, 3, 4, 5]
    var f: [i32; width(Pick<i64>(2))] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
    var g: [i32; narrow(Pick<i8>(3))] = [1, 2, 3]
    return a[7] + b[1] + c[3] + d[2] + e[4] + f[15] + g[2] + last_of<i16>() + last_of<i64>() - 51
    // 8 + 2 + 4 + 3 + 5 + 16 + 3 + 5 + 5 == 51
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-LABEL: CODEGEN C++: {{.*}}qualified_generic_call_extent.k
// IR-DAG:  ::qualified_generic_call_extent::Box<{{[^>]*}}>::sz()]
// IR-DAG:  ::qualified_generic_call_extent::W< ::qualified_generic_call_extent::Cfg{{.*}}>::get()]
// IR-DAG:  ::qualified_generic_call_extent::width( ::qualified_generic_call_extent::Pick<{{[^>]*}}>(2))]

// No static eval call is spelled through the bare class template.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE-NOT:  ::qualified_generic_call_extent::Box::sz()
// BARE-NOT:  ::qualified_generic_call_extent::W::get()
// BARE-NOT:  ::qualified_generic_call_extent::Pick(

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
