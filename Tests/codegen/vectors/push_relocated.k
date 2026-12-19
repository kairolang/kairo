// `[T]::push(v)` of a `@relocatable` COPY class with a written copy
// constructor and an observable destructor: the by-value parameter is dead
// after the push, so its bytes move into the slot. A temporary is built once,
// copied never and dropped only as the vector's element; a named argument is
// copied once, into the parameter, whether or not it is read again.
//
// XFAIL: *
// Waits on relocating a last-use by-value parameter into a container slot
// (`__builtin_construct_at` of such a parameter, a `@relocatable` type):
// the slot is written by the copy constructor, 1 copy and 1 drop for a
// temporary, 2 copies for a named value. Delete this XFAIL line when it passes.

static made:    i64 = 0
static copied:  i64 = 0
static moved:   i64 = 0
static dropped: i64 = 0

@relocatable
class Rc {
    var v: i32
    fn Rc(self, v: i32) {
        self.v = v
        made += 1
    }

    @copy fn Rc(self, const other: Self) {
        self.v = other.v
        copied += 1
    }

    fn op finally(self) {
        dropped += 1
    }
}

fn reset() {
    made    = 0
    copied  = 0
    dropped = 0
    moved   = 0
}

fn temp() -> i32 {
    reset()
    {
        var a: [Rc]
        a.reserve(4)
        a.push(Rc(1))
        if (made != 1) || (copied != 0) || (dropped != 0) {
            return 1
        }

        if a[0].v != 1 {
            return 2
        }
    }

    if (copied != 0) || (dropped != 1) {
        return 3
    }

    return 0
}

fn named_last_use() -> i32 {
    reset()
    {
        var a: [Rc]
        a.reserve(4)
        var c = Rc(2)
        a.push(c)
        if (made != 1) || (copied != 1) || (dropped != 0) {
            return 1
        }

        if a[0].v != 2 {
            return 2
        }
    }

    if (copied != 1) || (dropped != 2) {
        return 3
    }

    return 0
}

fn named_used_after() -> i32 {
    reset()
    {
        var a: [Rc]
        a.reserve(4)
        var c = Rc(3)
        a.push(c)
        if (made != 1) || (copied != 1) || (dropped != 0) {
            return 1
        }

        if (a[0].v != 3) || (c.v != 3) {
            return 2
        }
    }

    if (copied != 1) || (dropped != 2) {
        return 3
    }

    return 0
}

fn grown() -> i32 {
    reset()
    {
        var a: [Rc]
        var i: i32  = 0
        while i < 20 {
            a.push(Rc(i))
            i += 1
        }

        if (made != 20) || (copied != 0) || (dropped != 0) {
            return 1
        }

        if (a[0].v != 0) || (a[19].v != 19) {
            return 2
        }
    }

    if (copied != 0) || (dropped != 20) {
        return 3
    }

    return 0
}

fn main() -> i32 {
    var r = temp()
    if r != 0 {
        return 10 + r
    }

    r = named_last_use()
    if r != 0 {
        return 20 + r
    }

    r = named_used_after()
    if r != 0 {
        return 30 + r
    }

    r = grown()
    if r != 0 {
        return 40 + r
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
