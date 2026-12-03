// `[T]::pop()` and a drain's next/next_back move the element out of its slot
// into the `T?` they return. For a COPY class with a written copy constructor
// and an observable destructor that is one copy, and the only drops are the
// emptied slot and the returned value: no temporary is copied and dropped on
// the way.

static made:    i64 = 0
static copied:  i64 = 0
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

fn cp() -> i32 {
    {
        var a: [Cp]
        a.reserve(6)
        var i: i32 = 0
        while i < 6 {
            a.emplace(i)
            i += 1
        }

        a.pop() // slot + discarded value
        if (copied != 1) || (dropped != 2) {
            return 1
        }

        {
            var x? = a.pop() // slot only, x lives on
            if (copied != 2) || (dropped != 3) {
                return 2
            }

            if x == null {
                return 3
            }

            if x.v != 4 {
                return 4
            }
        }

        if dropped != 4 {
            return 5
        }

        {
            var d  = a.drain(2..4) // the range ends at the end
            var f? = d.next()
            if (copied != 3) || (dropped != 5) {
                return 6
            }

            var g? = d.next_back()
            if (copied != 4) || (dropped != 6) {
                return 7
            }

            if (f == null) || (g == null) {
                return 8
            }

            if (f.v != 2) || (g.v != 3) {
                return 8
            }
        }

        if a.size() != 2 {
            return 9
        }
    }

    // every Cp that came into being was destroyed once
    if made + copied != dropped {
        return 10
    }

    return 0
}

fn rc() -> i32 {
    made    = 0
    copied  = 0
    dropped = 0
    {
        var a: [Rc]
        a.emplace(1)
        a.emplace(2)
        a.pop()
        if (copied != 1) || (dropped != 2) {
            return 1
        }
    }

    if made + copied != dropped {
        return 2
    }

    return 0
}

fn main() -> i32 {
    var r = cp()
    if r != 0 {
        return 10 + r
    }

    r = rc()
    if r != 0 {
        return 30 + r
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
