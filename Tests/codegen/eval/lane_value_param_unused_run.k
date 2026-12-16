// A generic with a lane vector or mask as a value parameter that nothing
// instantiates, in a file with no other lane operation: its head still names
// the lane type, so the program compiles.
fn <eval V: __builtin_f32x4> lanes() -> i32 { return 0 }
fn <eval V: __builtin_m32x4> mask() -> i32 { return 1 }

fn main() -> i32 { return 3 }

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 3
