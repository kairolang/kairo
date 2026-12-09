// `@layout(c)` keeps a struct's fields in declared order, as
// `@layout(declared)` does: the struct is as large as C lays it out, in a
// declaration-scope `eval if` and at run time, where the same fields
// unmarked are stored in the order that leaves the least padding. The
// fields read back what was written.

@layout(c) struct Wire { var kind: u8; var len: u64; var crc: u8 }
struct Free { var kind: u8; var len: u64; var crc: u8 }

eval if (sizeof Wire == 24) && (sizeof Free == 16) { fn sizes_ok() -> bool { return true } } else { fn sizes_ok() -> bool { return false } }

fn main() -> i32 {
    if !sizes_ok() { return 1 }
    if (sizeof Wire != 24) || (sizeof Free != 16) { return 2 }
    var w = Wire { kind: 3, len: 40, crc: 9 }
    if w.kind != 3 || w.len != 40 || w.crc != 9 { return 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
