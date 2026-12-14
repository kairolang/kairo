// A zero-sized field takes no byte. Two fields of one zero-sized type and a
// u8 make one byte; zero-sized records nest; a zero-sized class field runs
// its constructor and destructor once each. A field a generic argument
// decides takes no byte for a zero-sized argument also in a class with a
// base or a virtual method. [T; 0] holds no element and no byte, aligned
// like T, as a field, a local or an argument; [void; N] holds N units.

var built: i32 = 0
var freed: i32 = 0

class Guard {
    fn Guard(self) { built += 1 }
    @copy fn Guard(self, const other: Self) { built += 1 }
    fn op finally(self) { freed += 1 }
}

struct Marker {}
struct Pair { var a: Marker; var b: Marker; var x: u8 }
struct Two { var a: Marker; var b: Marker }
struct Nest { var t: Two; var m: Marker; var p: Pair }
struct Holder { var n: u32; var g: Guard }
struct Al { var x: u8; var pad: [u64; 0] }
struct Voids { var v: [void; 3]; var x: u16 }

class Base { pub var k: u32 = 0 }
class <T> Derived derives Base { pub var t: T; pub var x: [u8; 4] }
class <T> Virt {
    pub var t: T
    pub var x: [u8; 8]
    virtual fn f(self) -> i32 { return 1 }
}

fn none(const z: [i32; 0]) -> usize { return z.size() }

fn main() -> i32 {
    if sizeof Pair != 1 || sizeof Two != 0 || sizeof Nest != 1 { return 1 }
    if sizeof Holder != 4 || sizeof Voids != 2 { return 2 }
    if sizeof Al != 8 || alignof Al != 8 || sizeof [u32; 0] != 0 || alignof [u32; 0] != 4 { return 3 }
    if sizeof Derived<Marker> != 8 || sizeof Derived<u8> != 12 { return 4 }
    if sizeof Virt<Marker> != 16 || sizeof Virt<u8> != 24 { return 5 }

    var p = Pair { a: Marker {}, b: Marker {}, x: 7 }
    var n = Nest { t: Two { a: Marker {}, b: Marker {} }, m: Marker {}, p: p }
    if n.p.x != 7 { return 6 }

    {
        var h = Holder { n: 3, g: Guard() }
        if built - freed != 1 || h.n != 3 { return 7 }
    }
    if built != freed { return 8 }

    var d: Derived<Marker>
    d.x[3] = 4
    d.k = 9
    if d.x[3] != 4 || d.k != 9 { return 9 }

    var z: [i32; 0]
    if z.size() != 0 || none(z) != 0 { return 10 }
    var a = Al { x: 5 }
    if a.x != 5 { return 11 }
    var v: Voids
    v.x = 2
    if v.v.size() != 3 || v.x != 2 { return 12 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
