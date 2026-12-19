// What the compiler cannot read through, in a handler: a call of a function
// value and of a virtual function (an override may be what runs) are each
// SC391W, as a C function is, and the handler vouches for them. A static
// function that only shares a name with an allocator's member
// (`Pool::resize(n)`, one parameter where an allocator's takes four) is no
// allocation.

fn spin() -> ! { while true { } }

fn note(code: i32) { }

static hook: fn(i32) = note

class Sink {
    virtual fn put(self, code: i32) { }
}

class Pool {
    pub static fn resize(n: usize) -> usize {
        return n
    }
}

fn tell(code: i32) {
    hook(code)
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    var s: Sink
    hook(Pool::resize(len) as i32)
    s.put(code)
    tell(code)
    spin()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_opaque.k:31:5: warning [SC391W]: 'on_crash' is the program's '@handler(crash)' and calls a function value, which the compiler cannot see into: it must neither allocate nor come back to the handler
// CHECK-DAG: handler_opaque.k:32:{{[0-9]+}}: warning [SC391W]: 'on_crash' is the program's '@handler(crash)' and calls the virtual function 'put', which the compiler cannot see into: it must neither allocate nor come back to the handler
// The function value two calls down is the same warning at the call that
// leads to it, with the place of the call itself.
// CHECK-DAG: handler_opaque.k:33:5: warning [SC391W]: 'on_crash' is the program's '@handler(crash)' and calls a function value, which the compiler cannot see into
// CHECK-DAG: handler_opaque.k:25:5: note{{.*}}: the call is here
// CHECK-NOT: error
