// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
//
// A tuple of a record that leaves a field unset is built where it is first
// given a value: by a later assignment, in braces, or in a constructor

struct Part {
    var ok: bool
    var n:  i32  = 2
}

class <T> Box {
    var t: (T, i32)
}

class Built {
    var t: (Part, i32)
    fn Built(self) {
        self.t = (Part { ok: true }, 5)
    }
}

fn main() -> i32 {
    var t: (Part, i32)
    t = (Part { ok: true }, 1)
    if !t.0.ok || t.0.n != 2 || t.1 != 1 {
        return 1
    }

    var b = Box<Part> { t: (Part { ok: true }, 3) }
    if !b.t.0.ok || b.t.1 != 3 {
        return 2
    }

    var c = Built()
    return if (c.t.0.ok && c.t.1 == 5) => 0 else => 3
}
