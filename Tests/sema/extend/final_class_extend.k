// A `final class` is closed to `extend`: every extend of it, plain or impl,
// and of any instance of a generic final class, is SC393E with a note at
// the class. A class that is not final, and `Sealed?`, another type, stay
// open.
interface Show { fn show(const self) -> i32 }
final class Sealed { pub var x: i32 = 1 }
extend Sealed { pub fn a(const self) -> i32 { return 1 } }
extend Sealed impl Show { pub fn show(const self) -> i32 { return 2 } }
final class <T> Box { pub var v: T }
extend Box<i32> { pub fn b(const self) -> i32 { return 3 } }
extend <T> Box<T> { pub fn c(const self) -> i32 { return 4 } }
class Open { pub var x: i32 = 1 }
extend Open { pub fn d(const self) -> i32 { return 5 } }
extend Sealed? { pub fn e(const self) -> i32 { return 6 } }
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: final_class_extend.k:7:1: error [SC393E]: 'Sealed' cannot be extended: it is a 'final' class
// CHECK-DAG: final_class_extend.k:8:1: error [SC393E]: 'Sealed' cannot be extended: it is a 'final' class
// CHECK-DAG: final_class_extend.k:6:1: note [SC393N]: 'final' here closes 'Sealed' to 'extend'
// CHECK-DAG: final_class_extend.k:10:1: error [SC393E]: 'Box<i32>' cannot be extended: it is a 'final' class
// CHECK-DAG: final_class_extend.k:11:1: error [SC393E]: 'Box<{{[A-Z]}}>' cannot be extended: it is a 'final' class
// CHECK-DAG: final_class_extend.k:9:1: note [SC393N]: 'final' here closes 'Box{{.*}}' to 'extend'
