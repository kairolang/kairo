// A partial specialization chosen by `requires sizeof T` or `alignof T` is
// decided for a record argument, void, an array of zero-sized elements and a
// record that holds only zero-sized fields, as it is for a builtin: the
// clause reads Kairo's size, which is 0 for every zero-sized type. The
// emitted partial reads the same number, so the instance Kairo picked is the
// one the backend builds.

struct Guard { }
struct Wide { var a: u64; var b: u64 }
struct Narrow { var a: u8; var b: u8 }
struct Zip { var g: Guard }

struct <T> Pick { var tag: u8 }
struct <T> Pick<T> requires sizeof T == 0 { var tag: u8; var extra: u8 }

struct <T> Big { var tag: u8 }
struct <T> Big<T> requires sizeof T > 8 { var tag: u8; var extra: u8 }

struct <T> Al { var tag: u8 }
struct <T> Al<T> requires alignof T >= 8 { var tag: u8; var extra: u8 }

fn main() -> i32 {
    if sizeof Pick<Guard> != 2 { return 1 }
    if sizeof Pick<void> != 2 { return 2 }
    if sizeof Pick<Zip> != 2 { return 3 }
    if sizeof Pick<[Guard; 3]> != 2 { return 4 }
    if sizeof Pick<i32> != 1 { return 5 }
    if sizeof Pick<Wide> != 1 { return 6 }
    if sizeof Pick<Narrow> != 1 { return 7 }

    if sizeof Big<Wide> != 2 { return 8 }
    if sizeof Big<Narrow> != 1 { return 9 }
    if sizeof Big<u64> != 1 { return 10 }

    if sizeof Al<Wide> != 2 { return 11 }
    if sizeof Al<Narrow> != 1 { return 12 }
    if sizeof Al<u64> != 2 { return 13 }

    var a = Pick<Guard> { tag: 1, extra: 2 }
    var b = Pick<Wide> { tag: 3 }
    if a.tag != 1 || a.extra != 2 || b.tag != 3 { return 14 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
