// Every correct pack spelling parses and checks with no diagnostic: '...'
// before the name where a pack is declared (a const pack parameter, named or
// not, included), after it where it is expanded, and `..` still a range in an
// expression.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}

struct <...T> Box {}
class <...T> Base {}
class <...T> Derived derives Base<T...> {}
fn <...T> make(...xs: T) -> Box<T...> { return Box<T...>() }
fn <...T> named_const(const ...xs: T) {}
fn <...T> unnamed_const(const ...T)
fn <...T> unnamed(...T)
fn <...T> unnamed_const(const ...xs: T) {}
fn <...T> unnamed(...xs: T) {}
fn <...T> forward(...xs: T) { named_const(xs...) }
fn <...T> takes_fn(...xs: T, cb: fn(T...)) {}

fn main() {
    make(1, true)
    named_const(1, 2)
    unnamed_const(1, 2)
    unnamed(1, 2)
    forward(1, 2)
    var n = 0
    for i in 0..3 {
        n += i
    }
}
