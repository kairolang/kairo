// The address of a local or of a by-value parameter, and a slice that views
// one, dangle once the function returns (ownership.mdx, Stack escape), so
// returning one is an error: directly, through a local, in a record literal
// or held by a closure. So is a view of a local left in a container that
// outlives it. An `unsafe` pointer, the caller's object, a static, and a
// pointer or a view that is replaced or taken back in time are accepted.

struct S {
    var n: i32      = 1
    var a: [i32; 3] = [1, 2, 3]
}

struct P {
    var p: *i32
}

struct F {
    var f: fn() -> i32
}

fn local() -> *i32 {
    var n = 1
    return &n
}

fn field() -> *const i32 {
    var s = S {}
    return const &s.n
}

fn param(s: S) -> *const i32 {
    return const &s.n
}

fn element() -> *i32? {
    var s = S {}
    return &s.a[1]
}

fn through_local() -> *i32 {
    var n  = 1
    var *p = &n
    return p
}

fn view() -> [i32;] {
    var v: [i32] = [1]
    return v
}

fn in_record() -> P {
    var n = 1
    return P { p: &n }
}

fn closure_in_record() -> F {
    var n = 1
    return F { f: fn ()|*n| -> i32 { return *n } }
}

fn copied_view() -> fn() -> i32 {
    var v: [i32]  = [1]
    var s: [i32;] = v
    return fn () -> i32 { return s[0] }
}

fn pushed(@inout out: [[i32;]]) {
    var v: [i32] = [1]
    out.push(v)
}

fn pushed_in_loop() -> usize {
    var all: [[i32;]] = []
    for i in 0..2 {
        var v: [i32] = [i]
        all.push(v)
    }

    return all.size()
}

class Stack {
    pub var views: [[i32;]]
    pub var top:   *i32?    = &null

    fn run(self) -> usize {
        var v: [i32] = [1]
        self.views.push(v)
        var n = self.views.size()
        self.views.pop()
        return n
    }

    fn swap(self) {
        var n     = 1
        var *old? = self.top
        self.top = &n
        self.top = old
    }
}

fn ok_unsafe() -> unsafe *i32 {
    var n = 1
    return unsafe &n
}

fn ok_inout(@inout s: S) -> *i32 {
    return &s.n
}

fn ok_const(const s: S) -> *const i32 {
    return const &s.n
}

fn ok_static() -> *i32 {
    static n: i32 = 1
    return &n
}

fn ok_replaced(q: *i32) -> *i32 {
    var n  = 1
    var *p = &n
    p = q
    return p
}

fn ok_pointee(q: *S) -> *i32 {
    return &q->n
}

fn main() -> i32 {
    return 0
}

struct V {
    var s: [i32;]
}

fn view_of_array() -> [i32;] {
    var a = [1, 2]
    return a
}

fn view_of_param(v: [i32]) -> [i32;] {
    return v
}

fn view_in_record() -> V {
    var v: [i32] = [1]
    return V { s: v }
}

fn ok_view(const v: [i32]) -> [const i32;] {
    return v
}

fn vector_element(a: i32) -> *const i32 {
    var v: [i32] = [a, a + 1]
    return &v[0]
}

fn map_value(m: {i32: i32}) -> *i32? {
    return &m[1]
}

fn ok_lent_element(const v: [i32]) -> *const i32 {
    return &v[0]
}

fn ok_slice_element(s: [i32;]) -> *i32 {
    return &s[0]
}

fn ok_unsafe_element(a: i32) -> unsafe *const i32 {
    var v: [i32] = [a, a + 1]
    return unsafe &v[0]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: address_of_local_returned.k:23:12: error [SC484E]: a pointer that borrows 'n' is returned from the function, but 'n' is destroyed at the end of its block
// CHECK-NEXT: address_of_local_returned.k:23:13: note [I900N]: the pointer borrows 'n' here
// CHECK: address_of_local_returned.k:28:12: error [SC484E]: a pointer that borrows 's' is returned from the function, but 's' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:32:12: error [SC484E]: a pointer that borrows 's' is returned from the function, but 's' is destroyed when the function returns
// CHECK: address_of_local_returned.k:37:12: error [SC484E]: a pointer that borrows 's' is returned from the function, but 's' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:43:12: error [SC484E]: a pointer that borrows 'n' is returned from the function, but 'n' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:48:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:53:12: error [SC484E]: a 'P' that borrows 'n' is returned from the function, but 'n' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:58:12: error [SC484E]: a 'F' that borrows 'n' is returned from the function, but 'n' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:64:12: error [SC484E]: a closure that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:69:14: error [SC484E]: a slice that borrows 'v' is stored by 'push' past the call, but 'v' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:76:18: error [SC484E]: a slice that borrows 'v' is stored by 'push' past the call, but 'v' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:141:12: error [SC484E]: a slice that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:145:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed when the function returns
// CHECK: address_of_local_returned.k:150:12: error [SC484E]: a 'V' that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:159:12: error [SC484E]: a pointer that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: address_of_local_returned.k:163:12: error [SC484E]: a pointer that borrows 'm' is returned from the function, but 'm' is destroyed when the function returns
