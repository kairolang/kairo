// Inside a closure body a read for the last time moves only the closure's
// own locals and by-value parameters. One read again after its move is
// SC052E (or SC182E for `??`, as in a function). A capture is the
// enclosing body's binding: `??` on it still cannot move it (SC182E). A
// NON_TRANSFER local returned from a closure would be moved, and has no
// move: SC051E.

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
    @move
    fn Box(self, other: Self) = default
}

class Pin {
    pub var v: i32 = 0
    pub fn Pin(self) {}
    pub fn Pin(self, x: i32) { self.v = x }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

fn coalesce_reread() -> usize {
    var f = fn () -> usize {
        var r: string? = "abc"
        var t = r ?? ""
        var again = r
        return t.size()
    }

    return f()
}

fn moved_then_read() -> i32 {
    var f = fn () -> i32 {
        var a = Box(1)
        var b = a
        return b.v + a.v
    }

    return f()
}

fn arm_then_read(c: bool) -> i32 {
    var f = fn (k: bool) -> i32 {
        var a = Box(1)
        var b = Box(2)
        var r = if (k) => (a) else => b
        return r.v + a.v
    }

    return f(c)
}

fn captured_local() -> usize {
    var r: string? = "abc"
    var f = fn () -> usize {
        var t = r ?? ""
        return t.size()
    }

    return f()
}

fn captured_param(r: string?) -> usize {
    var f = fn () -> usize {
        var t = r ?? ""
        return t.size()
    }

    return f()
}

fn non_transfer_local() -> i32 {
    var f = fn () -> Pin {
        var p = Pin(1)
        return p
    }

    return 0
}

fn non_transfer_param() -> i32 {
    var f = fn (p: Pin) -> Pin {
        return p
    }

    return 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      closure_local_moves_reject.k:26:17: error [SC182E]: {{.*}}'??' takes the value out of 'r' when it is not null, and that value cannot be copied
// CHECK-NEXT: closure_local_moves_reject.k:26:17: note [I900N]: 'r' is read again later, so it cannot be moved into the result
// CHECK:      closure_local_moves_reject.k:38:22: error [SC052E]: 'a' is used after being moved
// CHECK:      closure_local_moves_reject.k:49:22: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: closure_local_moves_reject.k:48:28: note [I900N]: 'a' was moved here, into the value of the 'if' expression
// CHECK:      closure_local_moves_reject.k:58:17: error [SC182E]: {{.*}}'??' takes the value out of 'r' when it is not null, and that value cannot be copied
// CHECK-NEXT: closure_local_moves_reject.k:58:17: note [I900N]: 'r' is not a local variable or by-value parameter read for the last time here, so it cannot be moved into the result
// CHECK:      closure_local_moves_reject.k:67:17: error [SC182E]: {{.*}}'??' takes the value out of 'r' when it is not null, and that value cannot be copied
// CHECK-NEXT: closure_local_moves_reject.k:67:17: note [I900N]: 'r' is not a local variable or by-value parameter read for the last time here, so it cannot be moved into the result
// CHECK:      closure_local_moves_reject.k:77:16: error [SC051E]: cannot move a value of type 'Pin': its move constructor is deleted
// CHECK:      closure_local_moves_reject.k:85:16: error [SC051E]: cannot move a value of type 'Pin': its move constructor is deleted
