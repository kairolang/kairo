// `offsetof C.f` of a field only the file may name (a class's variable, or
// one marked `priv`) answers the same at namespace scope, in an `eval`
// constant or a plain global, as in a function: the offset of a record
// whose layout is known is a constant there, so the backend's own access
// rules never see it. In a function the offset of a generic instance's
// private field is taken too. Each answer is checked against the field's
// address in an object, read by a method of the record.

class Box {
    var tag:    u8
    var secret: u64
    var tail:   u16

    fn Box(self) {
        self.tag    = 1
        self.secret = 2
        self.tail   = 3
    }

    fn secret_at(self) -> usize {
        return unsafe ((unsafe &self.secret) as usize) - unsafe ((unsafe &self) as usize)
    }

    fn tail_at(self) -> usize {
        return unsafe ((unsafe &self.tail) as usize) - unsafe ((unsafe &self) as usize)
    }
}

struct Plain {
    var a:      u8
    priv var b: u32
}

class <T> GBox {
    var tag:    u8
    var secret: T

    fn GBox(self, v: T) {
        self.tag    = 1
        self.secret = v
    }

    fn secret_at(self) -> usize {
        return unsafe ((unsafe &self.secret) as usize) - unsafe ((unsafe &self) as usize)
    }
}

eval BOX_SECRET: usize = offsetof Box.secret
var box_tail: usize    = offsetof Box.tail
eval PLAIN_B: usize    = offsetof Plain.b

fn main() -> i32 {
    var b = Box()
    if BOX_SECRET != b.secret_at() { return 1 }
    if offsetof Box.secret != b.secret_at() { return 2 }
    if box_tail != b.tail_at() { return 3 }
    var p = Plain { a: 1, b: 2 }
    if PLAIN_B != unsafe ((unsafe &p.b) as usize) - unsafe ((unsafe &p) as usize) { return 4 }
    var g = GBox<u64>(5)
    if offsetof GBox<u64>.secret != g.secret_at() { return 5 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
