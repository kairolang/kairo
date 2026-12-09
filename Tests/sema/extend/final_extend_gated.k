// A conditional block exists only where its clause holds. A `final extend`
// whose clause fails closes nothing, and an extend whose clause fails is
// no block for a final block or a `final class` to close; the same blocks
// with a clause that holds are SC393E as any block is.

ffi "c++" import "string"

struct Point { pub var x: i32 = 1 }
final extend Point { pub fn len(const self) -> i32 { return self.x } }
extend Point requires __builtin_is_declared<cxx::std::no_such>() { pub fn gone(const self) -> i32 { return 0 } }
extend Point requires __builtin_is_declared<cxx::std::string>() { pub fn here(const self) -> i32 { return 1 } }

struct Open { pub var x: i32 = 0 }
final extend Open requires __builtin_is_declared<cxx::std::no_such>() { pub fn a(const self) -> i32 { return 1 } }
extend Open { pub fn b(const self) -> i32 { return 2 } }

final class Sealed { pub var x: i32 = 0 }
extend Sealed requires __builtin_is_declared<cxx::std::no_such>() { pub fn a(const self) -> i32 { return 1 } }
extend Sealed requires __builtin_is_declared<cxx::std::string>() { pub fn b(const self) -> i32 { return 2 } }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: final_extend_gated.k:11:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend_gated.k:9:1: note [SC393N]: this 'final extend' closes 'Point'
// CHECK-DAG: final_extend_gated.k:19:1: error [SC393E]: 'Sealed' cannot be extended: it is a 'final' class
// CHECK-DAG: final_extend_gated.k:17:1: note [SC393N]: 'final' here closes 'Sealed' to 'extend'
