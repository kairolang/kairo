// A `*T` under `T derives Base` converts to `*Base` at the base subobject's
// address: `Second` is not the first base of `Both`, so the conversion
// moves the pointer, and a call through the converted pointer dispatches
// on the object's own class.

class First { pub var pad: i64 = 100 }
class Second {
    pub var s: i32 = 7
    virtual fn get(const self) -> i32 {
        return self.s
    }
}

class Both derives First, Second {
    override fn get(const self) -> i32 {
        return 40
    }
}

class Leaf derives Second { }

fn read(p: *Second) -> i32 {
    return p->get()
}

fn field(p: *const Second) -> i32 {
    return p->s
}

fn <T derives Second> via_call(x: *T) -> i32 = read(x)
fn <T derives Second> via_local(x: *const T) -> i32 {
    var up: *const Second = x
    return field(up)
}

fn <T derives Second> via_cast(x: *T) -> i32 = (x as *Second)->get()
fn <T derives Second> via_nullable(x: *T?) -> i32 {
    var up: *Second? = x
    return if (up?) => (up->get()) else => -1
}

fn main() -> i32 {
    var b            = Both()
    var l            = Leaf()
    var some: *Both? = &b
    var none: *Both? = null
    var r = via_call(&b) + via_local(const &b) + via_cast(&b) + via_nullable(
        some,
    )

    r += via_call(&l) + via_local(const &l) + via_nullable(none)
    // 40 + 7 + 40 + 40, then 7 + 7 - 1
    return r
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 140
