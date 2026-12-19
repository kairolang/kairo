// What `[T]::push(v)` costs per element, counted with a written copy
// constructor, a written move constructor and an observable destructor.
//
//   COPY class, not @relocatable: the by-value parameter is copied into the
//   slot (1 copy, and the temporary it was built in is dropped); a named
//   argument is copied into the parameter first (2 copies).
//   MOVE class: one move into the slot, and the moved-from argument is never
//   dropped.

static made:    i64 = 0
static copied:  i64 = 0
static moved:   i64 = 0
static dropped: i64 = 0

class Cp {
    var v: i32
    fn Cp(self, v: i32) {
        self.v = v
        made += 1
    }

    @copy fn Cp(self, const other: Self) {
        self.v = other.v
        copied += 1
    }

    fn op finally(self) {
        dropped += 1
    }
}

class Mv {
    var v: i32
    fn Mv(self, v: i32) {
        self.v = v
        made += 1
    }

    @move fn Mv(self, other: Self) {
        self.v  = other.v
        other.v = -1
        moved += 1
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

fn cp_temp() -> i32 {
    reset()
    {
        var a: [Cp]
        a.reserve(4)
        a.push(Cp(1))
        if (made != 1) || (copied != 1) || (dropped != 1) {
            return 1
        }

        if a[0].v != 1 {
            return 2
        }
    }

    if dropped != 2 {
        return 3
    }

    return 0
}

fn cp_named() -> i32 {
    reset()
    {
        var a: [Cp]
        a.reserve(4)
        var c = Cp(2)
        a.push(c)
        if (made != 1) || (copied != 2) || (dropped != 1) {
            return 1
        }

        if (a[0].v != 2) || (c.v != 2) {
            return 2
        }
    }

    if dropped != 3 {
        return 3
    }

    return 0
}

fn mv_temp() -> i32 {
    reset()
    {
        var a: [Mv]
        a.reserve(4)
        a.push(Mv(3))
        if (made != 1) || (moved != 1) || (copied != 0) || (dropped != 0) {
            return 1
        }

        if a[0].v != 3 {
            return 2
        }
    }

    if dropped != 1 {
        return 3
    }

    return 0
}

fn mv_named() -> i32 {
    reset()
    {
        var a: [Mv]
        a.reserve(4)
        var m = Mv(4)
        a.push(m)
        if (made != 1) || (moved != 1) || (dropped != 0) {
            return 1
        }

        if a[0].v != 4 {
            return 2
        }
    }

    if dropped != 1 {
        return 3
    }

    return 0
}

fn main() -> i32 {
    var r = cp_temp()
    if r != 0 {
        return 10 + r
    }

    r = cp_named()
    if r != 0 {
        return 20 + r
    }

    r = mv_temp()
    if r != 0 {
        return 30 + r
    }

    r = mv_named()
    if r != 0 {
        return 40 + r
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
