// The route the language reference names for a field whose storage depends
// on the argument: a partial specialization chosen by `requires sizeof T == 0`
// holds the field `@overlap`, the primary holds it as written. A zero-sized
// record argument picks the partial, a sized one the primary, and the field
// overlaps in the first, so the partial is two bytes and the primary is not.

struct Guard { }
struct <T> W { var x: T; var k: u8 }
struct <T> W<T> requires sizeof T == 0 { @overlap var x: T; var k: u8; var z: u8 }

fn main() -> i32 {
    if sizeof W<Guard> != 2 { return 1 }
    if sizeof W<i32> != 8 { return 2 }
    if offsetof W<Guard>.k != 0 { return 3 }

    var a = W<Guard> { x: Guard {}, k: 1, z: 2 }
    var b = W<i32> { x: 7, k: 3 }
    if a.k != 1 || a.z != 2 || b.x != 7 || b.k != 3 { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
