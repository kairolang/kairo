// An atomic is as large as its T and aligned to its size, also where the target
// aligns a plain T to less.

struct Pair { var a: u8; var n: atomic i64 }

@layout(declared) struct Kept { var a: u8; var n: atomic i64 }

eval assert sizeof(atomic i64) == 8, "size"
eval assert alignof(atomic i64) == 8, "alignment"
eval assert sizeof(atomic u8) == 1, "one byte"
eval assert alignof([atomic i64; 2]) == 8, "array alignment"
eval assert sizeof(Pair) == 16, "record"
eval assert sizeof(Kept) == 16, "record in declared order"

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: %kairo --type-check-only %s
// RUN: %kairo --type-check-only --target i686-unknown-linux-musl %s
