// A generator may yield a record that holds an array: the record is a value.
struct Pair {
    var a: [i32; 2]
}

fn pairs() -> yield Pair {
    yield Pair { a: [1, 2] }
    yield Pair { a: [3, 4] }
}

fn main() -> i32 {
    var sum = 0
    for var p in pairs() {
        sum += p.a[0] + p.a[1]
    }

    return if (sum == 10) => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
