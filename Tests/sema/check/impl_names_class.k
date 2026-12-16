// `impl` names an interface. A class, or any other type, in a bound, a
// `requires` clause or a condition is SC166E where it is written, whether or
// not anything uses the declaration (impl_clause_names_class.k has the `impl`
// clause of a type).

class V2 { }
enum E { A }
type Alias = V2
interface I { fn a(const self) -> i32 }

fn <T impl V2> f1(x: T) -> i32 { return 1 }
fn <T> f2(x: T) -> i32 requires T impl V2 { return 1 }
fn <T impl Alias> f3(x: T) -> i32 { return 1 }
fn <T impl i32> f4(x: T) -> i32 { return 1 }
fn <T impl E> f5(x: T) -> i32 { return 1 }
fn <T, U impl T> f6(x: T, y: U) -> i32 { return 1 }
class <A> K { pub static fn <V impl V2> make(u: V) -> i32 { return 1 } }
class <T impl V2> B { }
fn <T> f7(x: T) -> i32 {
    eval if T impl V2 { return 1 }
    return 2
}
interface HasT { type T impl V2 }
fn <T impl I> ok(x: T) -> i32 { return x.a() }

fn main() -> i32 {
    return f1(1) + f2(V2()) + f1<i32>(1) + K<i32>::make(4) + f7(1)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: impl_names_class.k:11:12: error [SC166E]: 'V2' is not an interface; 'impl' tests conformance to an interface
// CHECK-DAG: impl_names_class.k:11:12: note [I900N]: 'derives V2' asks for a class that derives 'V2'
// CHECK-DAG: :12:40: error [SC166E]: 'V2' is not an interface
// CHECK-DAG: :13:12: error [SC166E]: 'V2' is not an interface
// CHECK-DAG: :14:12: error [SC166E]: 'i32' is not an interface
// CHECK-DAG: :15:12: error [SC166E]: 'E' is not an interface
// CHECK-DAG: :16:15: error [SC166E]: 'T' is not an interface
// CHECK-DAG: :17:37: error [SC166E]: 'V2' is not an interface
// CHECK-DAG: :18:15: error [SC166E]: 'V2' is not an interface
// CHECK-DAG: :20:20: error [SC166E]: 'V2' is not an interface
// CHECK-DAG: :23:30: error [SC166E]: 'V2' is not an interface
