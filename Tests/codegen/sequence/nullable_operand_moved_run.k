// A nullable bound ahead of a later operand that has an effect is moved into
// the parameter that takes it, as the value inside it is on its own: a
// move-only payload is never copied, the operands run as written, and each
// value is released once.

var made:  [i32]
var freed: [i32; 10]

class Tr {
    pub var id: i32

    pub fn Tr(self, id: i32) {
        self.id = id
        made.push(id)
    }

    @move pub fn Tr(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    pub fn op finally(self) {
        freed[self.id as usize] += 1
    }
}

fn make(id: i32) -> Tr? {
    if id == 0 {
        return null
    }

    return Tr(id)
}

fn pick(x: Tr?, d: Tr) -> i32 {
    if x == null {
        return d.id
    }

    return unwrap!(x).id * 10 + d.id
}

fn <T> pick_any(x: T?, d: T) -> T {
    if x == null {
        return d
    }

    return x
}

fn <T> relay(x: T?, d: T) -> T {
    return pick_any(x, d)
}

fn main() -> i32 {
    if pick(make(1), Tr(2)) != 12 {
        return 1
    }

    if pick(make(0), Tr(3)) != 3 {
        return 2
    }

    if pick_any(make(4), Tr(5)).id != 4 {
        return 3
    }

    if relay(make(6), Tr(7)).id != 6 {
        return 4
    }

    for var i: i32 = 0; i < 7; ++i {
        if made[i as usize] != i + 1 {
            return 10 + i
        }

        if freed[(i + 1) as usize] != 1 {
            return 20 + i
        }
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
