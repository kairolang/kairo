// A target with 64-bit registers and 32-bit pointers has the pointer width of
// its ABI, not of its architecture: x32 and MIPS n32.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-target-info --target=x86_64-linux-muslx32 | %FileCheck %s
// RUN: %kairo %s --print-target-info --target=x86_64-linux-gnux32 | %FileCheck %s
// RUN: %kairo %s --print-target-info --target=mips64-linux-gnuabin32 | %FileCheck %s
// RUN: %kairo %s --print-target-info --target=mips64-linux-gnuabi64 --mabi n32 | %FileCheck %s
// CHECK: Pointer width:   32-bit
// RUN: %kairo %s --print-target-info --target=mips64-linux-gnuabi64 | %FileCheck %s --check-prefix=LP64
// LP64: Pointer width:   64-bit
