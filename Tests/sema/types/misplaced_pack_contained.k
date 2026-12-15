// A generic type or function whose type pack is not its last parameter is
// SC116E at the declaration. Every use of it is poisoned, silently, and
// the rest of the file keeps its checks: its other errors are reported.

struct <...A, B> Lead { pub var b: B }
type <...A, B> Al = B

class <...A, B> Klass {
    pub static fn make() -> i32 {
        return 1
    }
}

fn <...T, U> after(...args: T, u: U) -> i32 {
    return 0
}

fn <U, ...T> last(u: U, ...args: T) -> i32 {
    var n = 0
    for arg in args {
        n += one(arg)
    }

    return n
}

fn <T> one(x: T) -> i32 {
    return 1
}

fn take(p: Lead<i32, string>, q: Al<i32, bool>) -> i32 {
    var b = p.b
    return 0
}

fn uses() -> i32 {
    var a = after(1, true, u: "s")
    var v = after
    var l = Lead<i32, string> { b: "x" }
    var k = Klass<i32, string>()
    return a + Klass<i32, string>::make() + take(l, true)
}

enum <T, ...E> Listed { Ok { v: T }, Err { e: [E] }... }

fn main() -> i32 {
    var x: i32 = "str"
    return last("s", 1, "t") + uses()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="I011W"
// CHECK-DAG: misplaced_pack_contained.k:5:9: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: misplaced_pack_contained.k:6:7: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: misplaced_pack_contained.k:8:8: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: misplaced_pack_contained.k:14:5: error [SC116E]: a generic function whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: misplaced_pack_contained.k:44:{{[0-9]+}}: error [SC116E]: field 'e' of pack-expanded variant 'Err' builds a type from the pack
// CHECK-DAG: misplaced_pack_contained.k:47:{{[0-9]+}}: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK-DAG: misplaced_pack_contained.k:48:{{[0-9]+}}: error [SC182E]: cannot copy a value of type 'string' in 'last<string, i32, string>': 'arg' is an element of a pack, which a transfer copies
