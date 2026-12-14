// Whether an instance of a template with specializations is zero-sized is
// decided by the body selected for it, never by the primary's fields at its
// arguments: `S<Marker, i32>` is the 8-byte partial although the primary
// at those arguments would hold nothing, `S<*Marker, Marker>` holds nothing
// through its partial although the primary would hold a pointer, and an
// explicit spec is its own fields. A record holding each keeps every field
// at its own bytes.

struct Marker { }
class <T, U> S {
    pub var a: T
    fn S(self, a: T) { self.a = a }
}
class <P> S<P, i32> {
    pub var x: i64
    fn S(self, p: P) { self.x = 77 }
}
class <P> S<*P, P> {
    pub var p: P
    fn S(self, p: P) { self.p = p }
}
class <T> E {
    pub var a: T
}
class <> E<Marker> {
    pub var x: i64 = 5
}
class <> E<u8> { }

class Holder {
    pub var s: S<Marker, i32>
    pub var y: u8 = 2
    pub var z: S<*Marker, Marker>
    pub var e: E<Marker>
    pub var w: E<u8>
    pub var q: u8 = 3
    fn Holder(self) {
        self.s = S<Marker, i32>(Marker {})
        self.z = S<*Marker, Marker>(Marker {})
    }
}

fn main() -> i32 {
    if sizeof S<Marker, i32> != 8 { return 1 }
    if sizeof S<*Marker, Marker> != 0 { return 2 }
    if sizeof E<Marker> != 8 { return 3 }
    if sizeof E<u8> != 0 { return 4 }

    var h = Holder()
    h.y = 9
    h.q = 4
    if h.s.x != 77 { return 6 }
    if h.e.x != 5 { return 7 }
    if h.y != 9 || h.q != 4 { return 8 }
    h.s.x = 1
    h.e.x = 2
    if h.y != 9 || h.q != 4 || h.s.x != 1 || h.e.x != 2 { return 9 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
