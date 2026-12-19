// A function's `requires sizeof T == 0` is read the same way by both sides:
// the backend's clause carries Kairo's size, 0 for a zero-sized record and
// for void, where its own sizeof says 1 for an empty class.

struct Guard { }

fn <T> zero_sized() -> i32 requires sizeof T == 0 { return 1 }
fn <T> sized() -> i32 requires sizeof T != 0 { return 2 }

fn main() -> i32 {
    if zero_sized<Guard>() != 1 { return 1 }
    if zero_sized<void>() != 1 { return 2 }
    if sized<i32>() != 2 { return 3 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
