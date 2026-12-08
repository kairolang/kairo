// Two derived defaults for one associated type are refused at the conformer
// even when the generic function's signature names the type (`S::Node`) and
// the type is inherited. Declaring the type in the conformer
// chooses.

interface G { type Node
    fn get(const self) -> Self::Node }
interface D1 derives G { type Node = i64 }
interface D2 derives G { type Node = i32 }

class Split impl D1, D2 {
    fn get(const self) -> i32 { return 1 }
}
class Both impl D1, D2 {
    type Node = i32
    fn get(const self) -> i32 { return 1 }
}

fn <S impl D1> f(s: S) -> S::Node { return s.get() }

fn main() -> i32 {
    var a = f(Split())
    var b = f(Both())
    return 0
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="Both"
// CHECK: :11:18: error [SC161E]: 'Split' does not conform to 'D1': its interfaces give associated type 'Node' two defaults
// CHECK: :11:22: error [SC161E]: 'Split' does not conform to 'D2'
