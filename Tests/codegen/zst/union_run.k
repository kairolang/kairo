// A union whose members are all zero-sized, and an empty union, hold no
// byte: a memberless union, aligned to its widest member. A record of one
// and a u8 is one byte. A member reads and writes the value at the union's
// address, and a literal evaluates the value it names.

struct Marker {}
struct Big { var z: [u64; 0] }
union UE { var a: Marker; var b: Marker }
union Empty {}
union UA { var m: Marker; var z: Big }
union UF { var a: u32; var b: Marker }
struct Hold { var u: UE; var x: u8 }

var made: i32 = 0
fn mk() -> Marker { made += 1; return Marker {} }

fn main() -> i32 {
    if sizeof UE != 0 || sizeof Empty != 0 || alignof UE != 1 { return 1 }
    if sizeof UA != 0 || alignof UA != 8 { return 2 }
    if sizeof Hold != 1 || sizeof UF != 4 { return 3 }

    var u = UE { a: mk() }
    if made != 1 { return 4 }
    u.b = Marker {}
    var *p = &u.a
    var *q = &u.b
    unsafe {
        if (p as unsafe *u8) != (q as unsafe *u8) { return 5 }
    }

    var h = Hold { u: u, x: 9 }
    if h.x != 9 { return 6 }
    var e: Empty
    var f = UF { a: 3 }
    if f.a != 3 { return 7 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
