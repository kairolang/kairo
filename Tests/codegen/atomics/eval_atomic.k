// An `eval` function may keep an atomic local: at compile time its operators
// and methods compute what they do in the running program.

eval fn count(k: i64) -> i64 {
    var n: atomic i64 = 0
    for i in 0..k {
        n += i
        n *= 2
    }

    var was = n.swap(5)
    n.fetch_add(1)
    n.store(n.load() + 1)
    return was + n
}

fn main() -> i32 {
    var table: [u8; count(4) as usize]
    return if (table.size() == 29) => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
