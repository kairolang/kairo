// A field whose type can be neither copied nor moved is built where it
// stands, in the order of the declaration that serves the instance. A
// generic initializer (`F<T> { .. }`) written in the primary's order is
// still rejected when a partial specialization that may serve it declares
// the in-place fields in another order: no form runs that instance's
// fields as written. The note names the specialization. The concrete
// initializer passed by value is rejected; a local's is built as written.

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct <T> F { var a: i32; var p: Pin; var b: i32; var t: T }
struct <T> F<*T> { var b: i32; var p: Pin; var a: i32; var t: *T }

fn say(x: i32) -> i32 { return x }

fn <T> build(t: T) -> i32 {
    var f = F<T> { a: say(1), p: Pin(say(2)), b: say(3), t: t }
    return f.b
}

fn main() -> i32 {
    var x: i32 = 5
    var c = take(F<*i32> { a: say(1), p: Pin(say(2)), b: say(3), t: &x })
    return build(7) + build(&x) + c + local(&x)
}

fn take(f: F<*i32>) -> i32 { return f.b }

fn local(x: *i32) -> i32 {
    var c = F<*i32> { a: say(1), p: Pin(say(2)), b: say(3), t: x }
    return c.b
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=ICE,LOCAL
// ICE-NOT: internal compiler error
// LOCAL-NOT: partial_spec_init_in_place_reject.k:36:
// CHECK: partial_spec_init_in_place_reject.k:23:47: error [SC001E]: this field cannot run in the order written
// CHECK: partial_spec_init_in_place_reject.k:23:31: note [SC001N]: written before it, but a specialization that serves some instances of this initializer declares it after it
// CHECK: partial_spec_init_in_place_reject.k:18:{{[0-9]+}}: note [SC001N]: this specialization declares the fields in another order
// CHECK: partial_spec_init_in_place_reject.k:29:55: error [SC001E]: this field cannot run in the order written
// CHECK: partial_spec_init_in_place_reject.k:29:39: note [SC001N]: written before it, but declared after it; write the fields in declaration order, or initialize a local with this value
// CHECK-NOT: CL001E
