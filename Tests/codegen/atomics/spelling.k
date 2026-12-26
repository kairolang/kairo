// An `atomic T` is the class `__kairo_atomic<T>` wherever a type is written: a
// field, an element, a static, a global, a pointee at any depth. A qualifier in
// front of it is the place's own, and a plain type beside it stays plain.

class S {
    pub var    n: atomic i64          = 1
    pub var    a: [atomic i32; 4]
    pub var    g: [[atomic u8; 2]; 3]
    pub var    p: atomic unsafe *i64
    pub var    q: unsafe *atomic i64
    pub var    m: i64                 = 2
    pub static s: atomic u32          = 3

    fn S(self) {
        self.p = &null
        self.q = &null
    }
}

var top: atomic i64 = 5

fn safe(p: *atomic i64) -> i64 {
    return *p
}

fn raw(p: unsafe *atomic i64) -> i64 {
    return unsafe *p
}

fn deep(p: **atomic i64) -> i64 {
    return **p
}

fn read_only(p: *const atomic i64) -> i64 {
    return *p
}

fn whole(p: *[atomic i32; 4]) -> i32 {
    return (*p)[1]
}

fn main() -> i32 {
    var s = S()
    S::s += 1
    var n: atomic f64   = 1.5
    var w: volatile i64 = 1
    var ok = safe(&s.n) + raw(unsafe &s.n) + safe(&top) + read_only(const &s.n) + w
    return if (ok > 0 && whole(&s.a) == 0 && n > 1.0) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s --print-ir-no-deps --cache-dir %t.d | %FileCheck %s --check-prefix=CXX \
// RUN:   -DI64=%if host-darwin || host-windows %{"signed long long"%} %else %{"signed long"%}
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// CXX-DAG: {{^ *(public: )?}}::__kairo_atomic<[[I64]]> n = 1;
// CXX-DAG: {{^ *}}::__kairo_atomic<signed int> a[4] {
// CXX-DAG: {{^ *}}::__kairo_atomic<unsigned char> g[3][2] {
// CXX-DAG: {{^ *}}::__kairo_atomic<{{typename ?}}::__kairo_ma<[[I64]]>::t *> p {
// CXX-DAG: {{^ *}}::__kairo_atomic<[[I64]]> * q {
// CXX-DAG: {{^ *}}[[I64]] m = 2;
// CXX-DAG: static{{ ?}}::__kairo_atomic<unsigned int> s;
// CXX-DAG: extern{{ ?}}::__kairo_atomic<[[I64]]> top;
// CXX-DAG: safe({{ ?}}::__kairo_atomic<[[I64]]> * p)
// CXX-DAG: raw({{ ?}}::__kairo_atomic<[[I64]]> * p)
// CXX-DAG: deep({{ ?}}::__kairo_atomic<[[I64]]> * * p)
// CXX-DAG: read_only(const{{ ?}}::__kairo_atomic<[[I64]]> * p)
// CXX-DAG: whole({{ ?}}::__kairo_arr<{{ ?}}::__kairo_atomic<signed int>, 4> * p)
// CXX-DAG: {{^ *}}::__kairo_atomic<double> n =
// CXX-DAG: {{^ *}}volatile [[I64]] w = 1;
