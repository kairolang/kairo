// Overloads that take the argument at a type each: where an argument that
// is a generic construction or call can be the parameter type of more than one
// candidate, the call is ambiguous at that argument, and the error names those
// candidates. A literal
// that only one candidate takes (300 at i64 and not at u8) picks it; one that
// no candidate takes is no match.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }

fn which(b: Box<i64>) -> i32 { return 1 }
fn which(b: Box<f64>) -> i32 { return 2 }

fn pk(b: Box<u8>) -> i32 { return 3 }
fn pk(b: Box<i64>) -> i32 { return 4 }

class Two {
    pub var n: i32
    pub fn Two(self, b: Box<i64>) { self.n = 1 }
    pub fn Two(self, b: Box<f64>) { self.n = 2 }
    pub fn put(self, b: Box<u8>) -> i32 { return 3 }
    pub fn put(self, b: Box<i64>) -> i32 { return 4 }
}

class <T> Hold {
    pub var n: i32
    pub fn Hold(self, b: Box<i64>, t: T) { self.n = 1 }
    pub fn Hold(self, b: Box<f64>, t: T) { self.n = 2 }
}

fn main() -> i32 {
    var a = which(Box(7))
    var b = which(mk(7))
    var c = pk(Box(7))
    var d = Two(Box(7))
    var t = Two(Box<i64>(1))
    var e = t.put(Box(7))
    var f = Hold(Box(7), 1.5)
    var g = Hold<f64>(Box(7), 1.5)
    var none = which(Box("s"))
    var wide = pk(Box(300))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error [SC028E]"
// CHECK-DAG: generic_literal_expected_ambig_errors.k:36:13: error [SC064E]: call to 'which' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:37:13: error [SC064E]: call to 'which' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:38:13: error [SC064E]: call to 'pk' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:39:13: error [SC064E]: call to 'Two' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:41:13: error [SC064E]: call to 'put' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:42:13: error [SC064E]: call to 'Hold' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:43:13: error [SC064E]: call to 'Hold' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_ambig_errors.k:44:16: error [SC063E]: no matching overload for call to 'which'
// CHECK-DAG: note [I900N]: an argument can take the parameter type of each of these candidates: write its type arguments to choose
