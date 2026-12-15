// A closure that outlives what it borrows is an error wherever the borrow
// comes from (closures.mdx, Tether and Lifetime Safety): a method that
// returns a closure over `self`, kept past a temporary receiver; a function
// that returns one over its `@inout` argument or over a slice it copies in;
// a closure that returns a nested one over its own local; and one a callee
// stores into an object that outlives the captured local. The same calls on
// what lives long enough are accepted.

class C {
    pub var n:  i32         = 1
    pub var cb: fn() -> i32 = fn () -> i32 { return 0 }

    pub fn reader(self) -> fn() -> i32 {
        return fn () -> i32 { return self.n }
    }

    pub fn set(self, f: fn() -> i32) {
        self.cb = f
    }
}

fn make() -> C {
    return C()
}

fn make_vec() -> [i32] {
    return [1, 2]
}

fn over(@inout x: i32) -> fn() -> i32 {
    return fn ()|*x| -> i32 { return *x }
}

fn sum(s: [i32;]) -> fn() -> i32 {
    return fn () -> i32 { return s[0] + s[1] }
}

fn put(@inout c: C, f: fn() -> i32) {
    c.cb = f
}

fn ret_over() -> fn() -> i32 {
    var y = 1
    return over(&y)
}

fn fill(@inout c: C) {
    var x = 1
    put(&c, fn ()|*x| -> i32 { return *x })
}

fn fill_method(c: *C) {
    var x = 1
    c->set(fn ()|*x| -> i32 { return *x })
}

fn inner_block() -> i32 {
    var c = C()
    {
        var x = 2
        c.set(fn ()|*x| -> i32 { return *x })
    }

    return c.cb()
}

fn main() -> i32 {
    var a = make().reader()
    var b = sum(make_vec())

    var nested = fn () -> fn() -> i32 {
        var z = 3
        return fn ()|*z| -> i32 { return *z }
    }

    var c    = C()
    var ok_a = c.reader()
    var xs   = make_vec()
    var ok_b = sum(xs)
    var y    = 4
    var ok_c = over(&y)
    var ok_d = C()
    ok_d.set(fn ()|*y| -> i32 { return *y })
    var ok_e = fn () -> fn() -> i32 {
        var z = 5
        return fn () -> i32 { return z }
    }

    return a() + b() + nested()() + ok_a() + ok_b() + ok_c() + ok_d.cb() + ok_e()()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: closure_escape_through_calls.k:44:12: error [SC484E]: a closure that captures 'y' by pointer is returned from the function, but 'y' is destroyed at the end of its block
// CHECK-NEXT: closure_escape_through_calls.k:44:18: note [I900N]: 'y' is captured by pointer here
// CHECK-NEXT: closure_escape_through_calls.k:43:9: note [I900N]: 'y' is declared here
// CHECK: closure_escape_through_calls.k:49:13: error [SC484E]: a closure that captures 'x' by pointer is stored by 'put' past the call, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_escape_through_calls.k:49:19: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_escape_through_calls.k:48:9: note [I900N]: 'x' is declared here
// CHECK: closure_escape_through_calls.k:54:12: error [SC484E]: a closure that captures 'x' by pointer is stored by 'set' past the call, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_escape_through_calls.k:54:18: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_escape_through_calls.k:53:9: note [I900N]: 'x' is declared here
// CHECK: closure_escape_through_calls.k:61:15: error [SC484E]: a closure that captures 'x' by pointer is stored by 'set' past the call, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_escape_through_calls.k:61:21: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_escape_through_calls.k:60:13: note [I900N]: 'x' is declared here
// CHECK: closure_escape_through_calls.k:68:13: error [SC484E]: a closure that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: closure_escape_through_calls.k:68:13: note [I900N]: the closure borrows this temporary
// CHECK: closure_escape_through_calls.k:69:13: error [SC484E]: a closure that borrows a temporary initializes 'b', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: closure_escape_through_calls.k:69:17: note [I900N]: the closure borrows this temporary
// CHECK: closure_escape_through_calls.k:73:16: error [SC484E]: a closure that captures 'z' by pointer is returned from the function, but 'z' is destroyed at the end of its block
// CHECK-NEXT: closure_escape_through_calls.k:73:22: note [I900N]: 'z' is captured by pointer here
// CHECK-NEXT: closure_escape_through_calls.k:72:13: note [I900N]: 'z' is declared here
