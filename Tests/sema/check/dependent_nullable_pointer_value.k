// A nullable pointer a generic body holds is no pointer without a null check,
// and a safe one is no raw pointer with one either: only a cast makes it raw.

class Node {
    pub var n: i32 = 0
    fn Node(self) { }
}

class <T> Holder {
    pub var p: unsafe *T
    fn Holder(self, q: *T) {
        unsafe {
            self.p = q as unsafe *T
        }
    }
}

fn <T> same(xs: [*T]) -> *T {
    return xs.pop()
}

fn <T> to_const(xs: [*T]) -> *const T {
    return xs.pop()
}

fn <T> concrete(xs: [*Node]) -> *T {
    return xs.pop()
}

fn <T> built(xs: [*T]) {
    var h = Holder<T>(xs.pop())
}

fn <T> raw(xs: [*T]) -> unsafe *T {
    return xs.pop()
}

fn <T> raw_place(p: *T?) -> unsafe *T {
    return p
}

fn <T> raw_checked(p: *T?, d: unsafe *T) -> unsafe *T {
    if p? {
        return p
    }

    return d
}

fn <T> raw_cast(xs: [*T]) -> unsafe *T {
    unsafe {
        return xs.pop() as unsafe *T
    }
}

fn <T> checked(p: *T?, d: *T) -> *T {
    if p? {
        return p
    }

    return d
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :19:12: error [SC028E]: cannot convert '*T?' to '*T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :23:12: error [SC028E]: cannot convert '*T?' to '*const T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :27:12: error [SC028E]: cannot convert '*Node?' to '*T'{{$}}
// CHECK: :31:23: error [SC028E]: cannot convert '*T?' to '*T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :35:12: error [SC028E]: cannot convert '*T?' to 'unsafe *T'; a safe pointer becomes a raw one only explicitly
// CHECK: :39:12: error [SC028E]: cannot convert '*T?' to 'unsafe *T'; a safe pointer becomes a raw one only explicitly
// CHECK: :44:16: error [SC028E]: cannot convert '*T?' to 'unsafe *T'; a safe pointer becomes a raw one only explicitly
