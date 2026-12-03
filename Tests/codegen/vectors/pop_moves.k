// `[T]::pop()` of a move-only element: one move out of the slot into the
// returned `T?`, and two drops, the emptied slot and the returned value.
//
// XFAIL: *
// Waits on a move out of storage binding straight into a `T?`: `move(*p)`
// first makes a `T`, which the `T?` then moves again (two moves, three
// drops). Delete this XFAIL line when it passes.

static moves:      i64 = 0
static drops:      i64 = 0
static live_drops: i64 = 0

class Mv {
    var v:    i32
    var live: bool
    fn Mv(self, v: i32) {
        self.v    = v
        self.live = true
    }

    @move fn Mv(self, other: Self) {
        self.v     = other.v
        self.live  = other.live
        other.live = false
        moves += 1
    }

    fn op finally(self) {
        drops += 1
        if self.live {
            live_drops += 1
        }
    }
}

fn run() -> i32 {
    var a: [Mv]
    a.reserve(4)
    a.emplace(1)
    a.emplace(2)
    a.pop()
    if live_drops != 1 {
        return 1
    }

    if moves != 1 {
        return 2
    }

    if drops != 2 {
        return 3
    }

    return 0
}

fn main() -> i32 {
    return run()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
