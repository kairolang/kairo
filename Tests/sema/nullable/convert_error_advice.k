// The advice on a nullable that does not convert is right for the value in it:
// unwrap it where that value converts, cast it where only a raw pointer is
// wanted, and never take the address of a nullable for a pointer to its value.

class Node {
    pub var n: i32 = 0
    fn Node(self) { }
}

class Leaf derives pub Node {
    fn Leaf(self) { }
}

fn same(xs: [*Node]) -> *Node {
    return xs.pop()
}

fn to_const(xs: [*Node]) -> *const Node {
    return xs.pop()
}

fn to_base(xs: [*Leaf]) -> *Node {
    return xs.pop()
}

fn wider(xs: [i32]) -> i64 {
    return xs.pop()
}

fn raw(xs: [*Node]) -> unsafe *Node {
    return xs.pop()
}

fn raw_place(p: *Node?) -> unsafe *Node {
    return p
}

fn raw_cast(xs: [*Node]) -> unsafe *Node {
    unsafe {
        return xs.pop() as unsafe *Node
    }
}

fn no_address(xs: [i32]) -> *i32 {
    return xs.pop()
}

fn address(x: i32) -> *i32 {
    return x
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :15:12: error [SC028E]: cannot convert '*Node?' to '*Node'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :19:12: error [SC028E]: cannot convert '*Node?' to '*const Node'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :23:12: error [SC028E]: cannot convert '*Leaf?' to '*Node'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :27:12: error [SC028E]: cannot convert 'i32?' to 'i64'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :31:12: error [SC028E]: cannot convert '*Node?' to 'unsafe *Node'; a safe pointer becomes a raw one only explicitly
// CHECK: :35:12: error [SC028E]: cannot convert '*Node?' to 'unsafe *Node'; a safe pointer becomes a raw one only explicitly
// CHECK: :45:12: error [SC028E]: cannot convert 'i32?' to '*i32'{{$}}
// CHECK: :49:12: error [SC028E]: cannot convert 'i32' to '*i32'; take the address with '&'
