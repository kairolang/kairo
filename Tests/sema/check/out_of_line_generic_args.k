// The qualifier of a generic class's out-of-line member names the class's
// own type parameters, all of them, in order, and the definition declares
// them again after `fn` (language/classes-out-of-line.mdx, Generic classes).
// Each way of getting that wrong is one error at the segment or argument at
// fault, and none of them is the parse error (S047E) the `<` once was.

class <T> Box {
    var v: T

    pub fn get(const self) -> T
    pub fn set(self)
    pub fn peek(const self) -> i32
    pub fn both(self)
}

class Plain {
    pub fn f(self)
}

// not declared again after `fn`: reported, and still attaches (T is Box's)
// CHECK: :[[@LINE+1]]:4: error [R076E]: the type parameters of 'Box' are declared again after 'fn' in an out-of-line definition: 'fn <T> Box<T>::...'
fn Box<T>::get(const self) -> T = self.v

// more arguments than Box has parameters
// CHECK: :[[@LINE+1]]:11: error [R032E]: 'Box' has 1 type parameter(s), but this out-of-line definition names 2
fn <T, U> Box<T, U>::set(self) { }

// a renamed parameter: the qualifier spells Box's own names
// CHECK: :[[@LINE+1]]:12: error [R075E]: an out-of-line definition names the parameters of 'Box' as 'Box' declares them: expected 'T'
fn <U> Box<U>::peek(const self) -> i32 = 1

// a concrete argument is no parameter of Box's either
// CHECK: :[[@LINE+1]]:12: error [R075E]: an out-of-line definition names the parameters of 'Box' as 'Box' declares them: expected 'T'
fn <T> Box<i32>::both(self) { }

// a class with no parameters takes no `<...>`
// CHECK: :[[@LINE+1]]:8: error [R032E]: 'Plain' is not generic and takes no '<...>' in an out-of-line definition
fn <T> Plain<T>::f(self) { }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOPARSE
// NOPARSE-NOT: {{S047E|Internal Compiler Error}}
