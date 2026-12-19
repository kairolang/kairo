// A method that returns `self` of a MOVE class moves the receiver's object
// into its result, so the call leaves the caller's receiver moved-from: a
// later read of it is SC052E, as for a local passed to a by-value parameter.
// A receiver assigned again, a COPY class, a temporary and the last call of
// a chain leave nothing to read. A `const self` cannot be moved out of, so
// returning it from a MOVE class is SC182E.
//
//   1. a local receiver, read again; assigned again first
//   2. a chain: the first call moves its receiver, the second a temporary
//   3. a field receiver
//   4. a receiver through a pointer
//   5. a branch that returns self on one path: the receiver counts as moved
//   6. a COPY class: the receiver stays whole
//   7. a const self

class File {
    pub var fd: i32
    pub fn File(self, fd: i32) {
        self.fd = fd
    }

    @move
    pub fn File(self, other: Self) {
        self.fd  = other.fd
        other.fd = -1
    }
}

class Builder {
    pub var f: File
    pub fn Builder(self, f: File) {
        self.f = f
    }

    @move
    pub fn Builder(self, other: Self) {
        self.f = other.f
    }

    pub fn tag(self, fd: i32) -> Self {
        self.f = File(fd)
        return self
    }

    pub fn pick(self, take: bool) -> Self {
        if take {
            return self
        }

        return Builder(File(0))
    }

    pub fn peek(const self) -> Self {
        return self
        // DIAG: return_self_caller.k:[[@LINE-1]]:16: error [SC182E]: cannot copy a value of type 'Builder': it declares a move constructor and no copy constructor
        // DIAG: return_self_caller.k:[[@LINE-2]]:16: note [{{[A-Z0-9]+}}]: 'self' is const, so the transfer out of the function cannot move it, and moving is the only transfer its type has
    }
}

class Holder {
    pub var b: Builder
    pub fn Holder(self, b: Builder) {
        self.b = b
    }
}

class Pt {
    pub var x: i32
    pub fn Pt(self, x: i32) {
        self.x = x
    }

    @copy
    pub fn Pt(self, const other: Self) {
        self.x = other.x
    }

    pub fn me(self) -> Self {
        return self
    }
}

// 1.
fn local_reuse() -> i32 {
    var b = Builder(File(1))
    var c = b.tag(2)
    return b.f.fd
    // DIAG: return_self_caller.k:[[@LINE-1]]:12: error [SC052E]: 'b' is used after being moved
    // DIAG: return_self_caller.k:[[@LINE-3]]:13: note [{{[A-Z0-9]+}}]: 'b' was moved here, by the call to 'tag'
}

fn local_reassigned() -> i32 {
    var b = Builder(File(1))
    var c = b.tag(2)
    b = Builder(File(3))
    return b.f.fd + c.f.fd
}

// 2.
fn chain() -> i32 {
    var a = Builder(File(1))
    var c = a.tag(1).tag(2)
    return c.f.fd
}

fn chain_reuse() -> i32 {
    var a = Builder(File(1))
    var c = a.tag(1).tag(2)
    return a.f.fd
    // DIAG: return_self_caller.k:[[@LINE-1]]:12: error [SC052E]: 'a' is used after being moved
    // DIAG: return_self_caller.k:[[@LINE-3]]:13: note [{{[A-Z0-9]+}}]: 'a' was moved here, by the call to 'tag'
}

// 3.
fn field_reuse() -> i32 {
    var h = Holder(Builder(File(1)))
    var c = h.b.tag(2)
    return h.b.f.fd
    // DIAG: return_self_caller.k:[[@LINE-1]]:12: error [SC052E]: 'h.b' is used after being moved
    // DIAG: return_self_caller.k:[[@LINE-3]]:13: note [{{[A-Z0-9]+}}]: 'h.b' was moved here, by the call to 'tag'
}

fn temporary() -> i32 {
    var c = Builder(File(1)).tag(2)
    return c.f.fd
}

// 4.
fn pointer_reuse(q: *Builder) -> i32 {
    var c = q->tag(2)
    return q->f.fd
    // DIAG: return_self_caller.k:[[@LINE-1]]:12: error [SC052E]: {{.*}}is used after
    // DIAG: return_self_caller.k:[[@LINE-3]]:13: note [{{[A-Z0-9]+}}]: {{.*}}was moved here, by the call to 'tag'
}

// 5.
fn branch_reuse() -> i32 {
    var b = Builder(File(1))
    var c = b.pick(false)
    return b.f.fd
    // DIAG: return_self_caller.k:[[@LINE-1]]:12: error [SC052E]: 'b' is used after being moved
    // DIAG: return_self_caller.k:[[@LINE-3]]:13: note [{{[A-Z0-9]+}}]: 'b' was moved here, by the call to 'pick'
}

// 6.
fn copy_class() -> i32 {
    var a = Pt(1)
    var b = a.me()
    return a.x + b.x
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
