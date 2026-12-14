// An over-aligned zero-sized member ([u64; 0], aligned like u64) first or
// last, and beside another zero-sized member: at run time the record's
// size, alignment and the offset of its byte field are Sema's eval
// constants, so the C++ layout agrees with Kairo's.

struct Al { var x: u8; var pad: [u64; 0] }
struct Aligned { var z: [u64; 0]; var x: u8 }
struct Marker {}
struct Both { var m: Marker; var z: [u64; 0]; var x: u8 }

fn main() -> i32 {
    var a = Al { x: 1 }
    if sizeof Al != 8 || alignof Al != 8 { return 1 }
    if ((&a.x as usize) - (&a as usize)) != (offsetof Al.x) { return 2 }

    var b = Aligned { x: 2 }
    if sizeof Aligned != 8 || alignof Aligned != 8 { return 4 }
    if ((&b.x as usize) - (&b as usize)) != (offsetof Aligned.x) || (offsetof Aligned.x) != 0 { return 5 }
    if (&b as usize) % 8 != 0 || b.x != 2 || a.x != 1 { return 6 }

    var arr: [Aligned; 3] = [Aligned { x: 1 }, Aligned { x: 2 }, Aligned { x: 3 }]
    if (&arr[1] as usize) - (&arr[0] as usize) != 8 || arr[2].x != 3 { return 7 }

    var c = Both { x: 3 }
    if sizeof Both != 8 || alignof Both != 8 { return 3 }
    if ((&c.x as usize) - (&c as usize)) != (offsetof Both.x) || (offsetof Both.x) != 0 || c.x != 3 { return 8 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
