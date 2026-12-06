import self::one::*
import self::two::*

// one.k and two.k import each other, so each file's macros are collected
// ahead of its walk. The collecting read drops a dead `eval if` branch as
// the walk does: only the taken branch's PICK! and EXTRA! are defined.
fn main() -> i32 {
    return if one_val() + two_val() == 26 => 0 else => 1
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
