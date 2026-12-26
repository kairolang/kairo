// `derives` in a bound, a `requires` clause or a condition names a base class.
// An interface there is SC353E where it is written, whether or not anything
// uses the declaration, and the body adds no error of its own
// (impl_names_class.k has the class after `impl`).

interface Serialize { fn to_bytes(const self) -> i32 }
interface <T> Source { fn next(const self) -> T }
type Alias = Serialize
class Base {
    fn Base(self) { }
    fn id(const self) -> i32 { return 1 }
}
class <T> Keep { fn Keep(self) { } }
class <T> Shelf { fn Shelf(self) { } }
class Kid derives Shelf<i32> { fn Kid(self) { } }

fn <T derives Serialize> f1(value: T) -> i32 { return value.to_bytes() }
fn <T> f2(value: T) -> i32 requires T derives Serialize { return value.to_bytes() }
fn <T derives Alias> f3(value: T) -> i32 { return 0 }
fn <T derives Source<i32>> f4(value: T) -> i32 { return value.next() }
fn <T impl Serialize derives Serialize> f5(value: T) -> i32 { return 0 }
fn <T> f6(value: T) -> i32 requires !(T derives Serialize) { return 0 }
class <T derives Serialize> Box { fn Box(self) { } }
extend <T derives Serialize> Keep<T> { fn all(const self) -> i32 { return 0 } }

fn <T derives Base> ok1(value: T) -> i32 { return value.id() }
fn <T derives Shelf<i32>> ok2(value: T) -> i32 { return 0 }
fn <T derives Base impl Serialize> ok3(value: T) -> i32 { return value.id() + value.to_bytes() }
extend <T derives Base> Shelf<T> { fn all(const self) -> i32 { return 0 } }

fn main() -> i32 {
    return ok1(Base()) + ok2(Kid())
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: derives_names_interface.k:17:15: error [SC353E]: 'Serialize' is an interface; 'derives' tests for a base class, and 'impl' tests conformance to an interface
// CHECK-DAG: derives_names_interface.k:6:11: note [SC353N]: 'Serialize' is declared here
// CHECK-DAG: :18:47: error [SC353E]: 'Serialize' is an interface
// CHECK-DAG: :19:15: error [SC353E]: 'Serialize' is an interface
// CHECK-DAG: :20:15: error [SC353E]: 'Source<i32>' is an interface
// CHECK-DAG: derives_names_interface.k:7:15: note [SC353N]: 'Source<i32>' is declared here
// CHECK-DAG: :21:30: error [SC353E]: 'Serialize' is an interface
// CHECK-DAG: :22:49: error [SC353E]: 'Serialize' is an interface
// CHECK-DAG: :23:18: error [SC353E]: 'Serialize' is an interface
// CHECK-DAG: :24:19: error [SC353E]: 'Serialize' is an interface
// CHECK-DAG: fix-it:"{{.*}}derives_names_interface.k":{17:7-17:14}:"impl"
// CHECK-DAG: fix-it:"{{.*}}derives_names_interface.k":{18:39-18:46}:"impl"
// CHECK-DAG: fix-it:"{{.*}}derives_names_interface.k":{21:22-21:29}:"impl"
