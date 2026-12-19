// A generic member or function whose parameter is taken by value is ordered
// by its bounds like any other overload: of two declarations that both apply,
// the one whose bounds include the other's wins (functions-overloading.mdx,
// requires.mdx#choosing-among-overloads). Written with a by-value parameter of
// a generic type the two declarations are one C++ template pair clang cannot
// order, so the use is CL001E; the const-parameter spelling of the same
// declarations works (extension_bounded_param_run.k).
//
// XFAIL: *
// Waits on ordering two constrained overloads whose by-value generic parameter
// is a non-deduced context in the emitted head. When it XPASSes, delete the
// XFAIL line.

interface Small {
    fn small(const self) -> i32
}

interface Big {
    fn big(const self) -> i32
}

class A {
    pub fn A(self) { }
}

class B {
    pub fn B(self) { }
}

extend A impl Small {
    fn small(const self) -> i32 = 1
}

extend A impl Big {
    fn big(const self) -> i32 = 2
}

extend B impl Small {
    fn small(const self) -> i32 = 3
}

class <T> Box {
    pub var v: T
}

extend <T> Box<T> {
    pub fn <C impl Small> nested(self, c: C) -> i32 = 60 + c.small()
}

extend <T impl Small> Box<T> {
    pub fn <C impl Small> nested(self, c: C) -> i32 = 70 + c.small()
}

fn <C impl Small> pick(c: C) -> i32 {
    return 10 + c.small()
}

fn <C impl Small> pick(c: C) -> i32 requires C impl Big {
    return 20 + c.small()
}

fn main() -> i32 {
    var a = Box<A> { v: A() }
    var r = (a.nested(B()) - 73) + (a.nested<A>(A()) - 71)
    r += (pick(A()) - 21) + (pick(B()) - 13)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
