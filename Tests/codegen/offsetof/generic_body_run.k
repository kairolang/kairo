// `offsetof Rec<T>.g` in a body generic over T is the type form on that
// instance: the offset is decided per instance and equals the concrete
// instance's, written outside the body.

struct Marker { var a: u64 }
struct <T> Rec { var f: u8; var g: T }

fn <T> pos() -> usize {
    return offsetof Rec<T>.g
}

fn main() -> i32 {
    if pos<u8>() != (offsetof Rec<u8>.g) { return 1 }
    if pos<i32>() != (offsetof Rec<i32>.g) { return 2 }
    if pos<u64>() != (offsetof Rec<u64>.g) { return 3 }
    if pos<Marker>() != (offsetof Rec<Marker>.g) { return 4 }
    if pos<u64>() <= pos<u8>() { return 5 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
