// An enum with one variant whose payload is all zero-sized holds no byte:
// no tag, no payload store, its discriminant the constant 0. An enum whose
// payloads are all zero-sized is its tag alone; one with a sized payload
// sizes from it. A closed one-variant enum with no payload holds no byte
// either (codegen/zst/plain_enum_run.k). Building
// a variant builds its payload once and dropping the enum drops it once;
// a match reads the payload's zero-sized fields.

var built: i32 = 0
var freed: i32 = 0

class Guard {
    fn Guard(self) { built += 1 }
    @copy fn Guard(self, const other: Self) { built += 1 }
    fn op finally(self) { freed += 1 }
}

struct Marker {}
enum One { A { e: Marker, f: Marker } }
enum Two { A { e: Marker }, B { f: Marker }, C }
enum Mix { A { e: Marker }, B { x: u32 } }
enum Plain { A }
enum Held { A { g: Guard } }
struct Wrap { var o: One = One::A { e: Marker {}, f: Marker {} }; var x: u8 }

fn pick(o: One) -> i32 = match o {
    case .A(var e) => 7
}

fn which(t: Two) -> i32 = match t {
    case .A(var e) => 1
    case .B(var f) => 2
    case .C        => 3
}

fn main() -> i32 {
    if sizeof One != 0 || alignof One != 1 { return 1 }
    if sizeof Two != 1 || sizeof Mix != 8 || sizeof Plain != 0 { return 2 }
    if sizeof Wrap != 1 || sizeof Held != 0 { return 3 }

    var o = One::A { e: Marker {}, f: Marker {} }
    if pick(o) != 7 { return 4 }
    var w = Wrap { o: o, x: 5 }
    if w.x != 5 || pick(w.o) != 7 { return 5 }

    if which(Two::A { e: Marker {} }) != 1 || which(Two::B { f: Marker {} }) != 2 || which(Two::C) != 3 { return 6 }
    var t = Two::B { f: Marker {} }
    var u = t
    if which(u) != 2 { return 7 }

    {
        var h = Held::A { g: Guard() }
        if built - freed != 1 { return 8 }
    }
    if built != freed { return 9 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
