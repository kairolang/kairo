// A NON_TRANSFER argument is no error where the instance never moves the T:
// a pointer parameter, a const parameter, a record whose field is a pointer
// to it, and a local or field built in place (no initializer, a default
// that constructs it, an initializer's field), which the backend builds in
// its own storage. A record that holds the T by value is itself unmovable,
// and only a move of it is refused. non_transfer_generic_holds.k has the
// refused ones.

interface Make {
    fn Make(self)
}

class Pin impl Make {
    pub var n: i32 = 0
    fn Pin(self) { }
    @copy
    fn Pin(self, const other: Self) = delete
    @move
    fn Pin(self, other: Self) = delete
}

fn <T> peek(p: *T) -> i32 {
    return 0
}

fn <T> look(const x: T) -> i32 {
    return 0
}

fn <T impl Make> local_t(p: *T) -> i32 {
    var t: T = T()
    var w: T
    return 0
}

class <T> Box {
    pub var p: *T
    fn Box(self, p: *T) {
        self.p = p
    }

    fn get(self) -> *T {
        return self.p
    }
}

class <T impl Make> Holder {
    pub var v: T = T()
}

class <T impl Make> Outer {
    pub var h: Holder<T> = Holder<T>()
}

struct <T> G { var v: i32; var t: T }

fn main() -> i32 {
    var pin = Pin()
    var b   = Box<Pin>(&pin)
    var o   = Outer<Pin>()
    var g   = G<Pin> { t: Pin(), v: 2 }
    return peek(&pin) + look(pin) + b.get()->n + local_t(&pin) + o.h.v.n + g.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
