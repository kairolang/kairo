// A type parameter list that opens inside a scope that already binds the
// name is one error at the repeated name, with a note at the parameter it
// repeats: a method's `<T>` in `class <T>`, the same in an extension of a
// struct, an enum or a class and in an interface, a generic type inside a
// generic type, and a closure or a local function inside a generic function.

class <T> Box {
    var v: T

    // CHECK: :[[@LINE+2]]:13: error [R081E]: 'T' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-4]]:8: note [R081N]: 'T' is declared here
    pub fn <T> get(self, x: T) -> T { return x }
}

struct <S> Cell { var v: S }

extend <S> Cell<S> {
    // CHECK: :[[@LINE+2]]:13: error [R081E]: 'S' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:9: note [R081N]: 'S' is declared here
    pub fn <S> put(self, x: S) { }
}

enum <E> Opt { Some { v: E }, None }

extend <E> Opt<E> {
    // CHECK: :[[@LINE+2]]:13: error [R081E]: 'E' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:9: note [R081N]: 'E' is declared here
    pub fn <E> pick(const self, x: E) -> E { return x }
}

interface <I> Shape {
    // CHECK: :[[@LINE+2]]:13: error [R081E]: 'I' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:12: note [R081N]: 'I' is declared here
    pub fn <I> size(const self, x: I) -> I
}

class <U> Holder { var v: U }

extend <U> Holder<U> {
    // CHECK: :[[@LINE+2]]:13: error [R081E]: 'U' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:9: note [R081N]: 'U' is declared here
    pub fn <U> swap(self, x: U) -> U { return x }
}

class <A> Outer {
    // CHECK: :[[@LINE+2]]:12: error [R081E]: 'A' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:8: note [R081N]: 'A' is declared here
    class <A> Inner { var v: A }
}

// the second parameter of a list is checked as well as the first
class <K, V> Pair {
    // CHECK: :[[@LINE+2]]:16: error [R081E]: 'V' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:11: note [R081N]: 'V' is declared here
    pub fn <W, V> both(self, a: W, b: V) { }
}

fn <T> closure_in_generic(x: T) -> T {
    // CHECK: :[[@LINE+2]]:18: error [R081E]: 'T' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:5: note [R081N]: 'T' is declared here
    var id = fn <T>(y: T) -> T { return y }
    return id(x)
}

fn <T> local_fn_in_generic(x: T) -> T {
    // CHECK: :[[@LINE+2]]:9: error [R081E]: 'T' already names a type parameter of the enclosing declaration, so it cannot name this one
    // CHECK: :[[@LINE-2]]:5: note [R081N]: 'T' is declared here
    fn <T> inner(y: T) -> T { return y }
    return inner(x)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="CL001E"
// RUN: { %kairo %s -c -o %t.o 2>&1 || true; } | %FileCheck %s --implicit-check-not="CL001E"
