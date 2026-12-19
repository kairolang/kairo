// A literal at overloads is ambiguous when more than one candidate takes it
// at a type of its own, the default type's candidate included, whether it is
// written plainly or inside a construction or a generic call. Writing the type
// arguments chooses, and a typed value decides its own type.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }

fn plain(x: i32) -> i32 { return 1 }
fn plain(x: i64) -> i32 { return 2 }

fn pick(b: Box<i32>) -> i32 { return 3 }
fn pick(b: Box<i64>) -> i32 { return 4 }

class Two {
    pub var n: i32
    pub fn Two(self, b: Box<i32>) { self.n = 5 }
    pub fn Two(self, b: Box<i64>) { self.n = 6 }
    pub fn put(self, b: Box<i32>) -> i32 { return 7 }
    pub fn put(self, b: Box<i64>) -> i32 { return 8 }
}

fn main() -> i32 {
    var x: i32 = 5
    var t = Two(Box<i64>(1))
    var a = plain(4)
    var b = pick(Box(7))
    var c = pick(mk(7))
    var d = Two(Box(7))
    var e = t.put(Box(7))
    var ok1 = pick(Box<i32>(7))
    var ok2 = pick(Box<i64>(7))
    var ok3 = pick(mk<i64>(7))
    var ok4 = pick(Box(x))
    var ok5 = t.put(Box<i64>(7))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error [SC063E]" --implicit-check-not="error [SC028E]"
// CHECK-DAG: generic_literal_overload_ambiguous.k:30:13: error [SC064E]: call to 'plain' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_overload_ambiguous.k:31:13: error [SC064E]: call to 'pick' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_overload_ambiguous.k:32:13: error [SC064E]: call to 'pick' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_overload_ambiguous.k:33:13: error [SC064E]: call to 'Two' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_overload_ambiguous.k:34:13: error [SC064E]: call to 'put' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: note [I900N]: candidate declared here
// CHECK-DAG: note [I900N]: an argument can take the parameter type of each of these candidates: write its type arguments to choose
