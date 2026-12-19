// `return self` in a method of a MOVE class moves the receiver's object into
// the result: the result is built by the class's move constructor and the
// receiver is left as that constructor leaves it. A builder chained through
// temporaries, a field, a pointer and a temporary receiver, a class with a
// finalizer, a branch that returns self on one path, and a generic class
// whose instance is MOVE all keep one live owner of each resource. A COPY
// class keeps copying, and the receiver stays usable.

var closed:     i32 = 0
var closed_sum: i32 = 0
var released:   i32 = 0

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

    fn op finally(self) {
        if self.fd != -1 {
            closed += 1
            closed_sum += self.fd
        }
    }
}

class Builder {
    pub var f: File
    pub var n: i32
    pub fn Builder(self, f: File) {
        self.f = f
        self.n = 0
    }

    @move
    pub fn Builder(self, other: Self) {
        self.f = other.f
        self.n = other.n
    }

    pub fn tag(self, n: i32) -> Self {
        self.n = n
        return self
    }

    pub fn pick(self, take: bool) -> Self {
        if take {
            return self
        }

        return Builder(File(100))
    }
}

class Holder {
    pub var b: Builder
    pub fn Holder(self, b: Builder) {
        self.b = b
    }
}

class Guard {
    pub var id: i32
    pub fn Guard(self, id: i32) {
        self.id = id
    }

    @move
    pub fn Guard(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            released += self.id
        }
    }

    pub fn renamed(self, id: i32) -> Self {
        self.id = id
        return self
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

class <T> Cell {
    pub var v: T
    pub var n: i32
    pub fn Cell(self, v: T) {
        self.v = v
        self.n = 0
    }

    pub fn bump(self) -> Self {
        self.n += 1
        return self
    }
}

fn chained() -> i32 {
    var b = Builder(File(1))
    var c = b.tag(2).tag(3)
    return c.n * 10 + c.f.fd
}

fn field_receiver() -> i32 {
    var h = Holder(Builder(File(5)))
    var c = h.b.tag(7)
    h.b = Builder(File(9))
    return c.n + c.f.fd + h.b.f.fd
}

fn temporary_receiver() -> i32 {
    var c = Builder(File(2)).tag(4)
    return c.n + c.f.fd
}

fn pointer_receiver() -> i32 {
    var b  = Builder(File(3))
    var *p = &b
    var c  = p->tag(8)
    return c.n + c.f.fd
}

fn branch_taken() -> i32 {
    var b = Builder(File(4))
    var c = b.pick(true)
    return c.f.fd
}

fn branch_not_taken() -> i32 {
    var b = Builder(File(6))
    var c = b.pick(false)
    return c.f.fd
}

fn finalizer() -> i32 {
    var g = Guard(1)
    var h = g.renamed(5)
    return h.id
}

fn copy_keeps_receiver() -> i32 {
    var a = Pt(2)
    var b = a.me()
    b.x += 1
    return a.x * 10 + b.x
}

fn generic_written() -> i32 {
    var a = Cell<File>(File(11))
    var b = a.bump().bump()
    return b.n * 100 + b.v.fd
}

fn generic_inferred() -> i32 {
    var a = Cell(File(12))
    var b = a.bump().bump().bump()
    return b.n * 100 + b.v.fd
}

fn generic_copy() -> i32 {
    var a = Cell(7)
    var b = a.bump()
    return a.n * 100 + b.n * 10 + b.v
}

fn reset() {
    closed     = 0
    closed_sum = 0
    released   = 0
}

fn main() -> i32 {
    reset()
    if chained() != 31 || closed != 1 || closed_sum != 1 {
        return 1
    }

    reset()
    if field_receiver() != 21 || closed != 2 || closed_sum != 14 {
        return 2
    }

    reset()
    if temporary_receiver() != 6 || closed != 1 || closed_sum != 2 {
        return 3
    }

    reset()
    if pointer_receiver() != 11 || closed != 1 || closed_sum != 3 {
        return 4
    }

    reset()
    if branch_taken() != 4 || closed != 1 || closed_sum != 4 {
        return 5
    }

    reset()
    if branch_not_taken() != 100 || closed != 2 || closed_sum != 106 {
        return 6
    }

    reset()
    if finalizer() != 5 || released != 5 {
        return 7
    }

    if copy_keeps_receiver() != 23 {
        return 8
    }

    reset()
    if generic_written() != 211 || closed != 1 || closed_sum != 11 {
        return 9
    }

    reset()
    if generic_inferred() != 312 || closed != 1 || closed_sum != 12 {
        return 10
    }

    if generic_copy() != 117 {
        return 11
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
