// A call's result keeps what the callee keeps: a function that returns a
// generator over its `self` or `@inout` argument, or returns a parameter's
// value, passes the argument's borrow on, and so does a generator's frame,
// which copies its plain parameters. A slice made from a slice literal or a
// temporary vector views a temporary, and a method found through a
// conversion of the receiver (`v.windows(2)` on a vector) runs on the
// conversion's result, also a temporary. Kept past the statement, the
// result dangles: an error at the escape with a note at the borrow.

class L {
    pub var n: i32 = 3
    fn gen(const self) -> yield i32 {
        for i in 0..self.n { yield i }
    }

    fn items(const self) -> Yield<i32> {
        return self.gen()
    }
}

fn make() -> L { return L() }

fn make_vec() -> [i32] {
    var v: [i32] = [1, 2]
    return v
}

fn id(s: [i32;]) -> [i32;] { return s }
fn id2(s: [i32;]) -> [i32;] = id(s)

fn walk(s: [i32;]) -> yield i32 {
    for x in s { yield x }
}

fn kept_items() -> Yield<i32> {
    return make().items()
}

fn main() -> i32 {
    var a = make().items()
    var t = id([1, 2])
    var u = id2([3])
    var g = walk([4, 5])
    var h = walk(make_vec())
    var v: [i32] = [1, 2, 3]
    var w = v.windows(2)
    t = id([6])
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generator_escape_call.k:36:12: error [SC001E]: a generator that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:36:12: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_call.k:40:13: error [SC001E]: a generator that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:40:13: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_call.k:41:13: error [SC001E]: a slice that borrows a temporary initializes 't', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:41:16: note [I900N]: the slice borrows this temporary
// CHECK: generator_escape_call.k:42:13: error [SC001E]: a slice that borrows a temporary initializes 'u', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:42:17: note [I900N]: the slice borrows this temporary
// CHECK: generator_escape_call.k:43:13: error [SC001E]: a generator that borrows a temporary initializes 'g', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:43:18: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_call.k:44:13: error [SC001E]: a generator that borrows a temporary initializes 'h', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:44:18: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_call.k:46:13: error [SC001E]: a generator that borrows a temporary initializes 'w', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:46:13: note [I900N]: the generator borrows the temporary '{{.+}}' this converts to
// CHECK: generator_escape_call.k:47:9: error [SC001E]: a slice that borrows a temporary is assigned, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_call.k:47:12: note [I900N]: the slice borrows this temporary
