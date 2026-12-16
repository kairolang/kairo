fn <T> make() -> [T] { return [] }
fn <T> from_default(x: i32, d: [T] = []) -> usize = sizeof T
fn <T> by_value(x: i32, t: T? = null) -> i32 = x
fn <A, B> app(f: fn(A) -> B, x: A) -> B = f(x)
fn <T> id(x: T) -> T = x
class <T> Stack { pub var items: [T]  pub fn Stack(self) { self.items = [] } }
class <T> Box { pub var v: T  pub fn Box(self, v: T) { self.v = v } }

fn main() -> i32 {
    var a = make()                       // T appears only in the result
    var b = make<i64>()                  // written, so no error
    var c = from_default(1)              // T appears only in a default
    var d = by_value(1)                  // so does T? with a null default
    var s = Stack()                      // no constructor argument names T
    var e: i32 = 1
    var f = app(id, e)                   // a generic function named as an argument deduces none
    return 0
}

// --- lit wiring ---
// A generic parameter no argument can give is an error at the call, and the note says that
// the parameters could not all be deduced; a class construction names the class's own
// parameter and the form that writes it.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: infer_cannot_deduce_errors.k:10:13: error [SC063E]: no matching overload for call to 'make'
// CHECK-NEXT: infer_cannot_deduce_errors.k:1:1: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments
// CHECK: infer_cannot_deduce_errors.k:12:13: error [SC063E]: no matching overload for call to 'from_default'
// CHECK: infer_cannot_deduce_errors.k:13:13: error [SC063E]: no matching overload for call to 'by_value'
// CHECK: infer_cannot_deduce_errors.k:14:13: error [SC063E]: no matching overload for call to 'Stack'
// CHECK-NEXT: infer_cannot_deduce_errors.k:6:{{[0-9]+}}: note [I900N]: candidate not viable: could not deduce 'T' of 'Stack' from the arguments; write it, 'Stack<...>'
// CHECK: infer_cannot_deduce_errors.k:16:13: error [SC063E]: no matching overload for call to 'app'
// CHECK-NEXT: infer_cannot_deduce_errors.k:4:1: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; a function named as an argument deduces none, write its generic arguments
// CHECK-NOT: error
