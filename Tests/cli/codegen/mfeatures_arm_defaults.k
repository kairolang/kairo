// The user's --mfeatures words win over the driver's default FPU words on
// armv7, in the backend as in Kairo's own subtarget query. The armv7
// default FPU is VFPv3 and its words include -fp16 and -vfp4d16, which the
// backend applies after every + word, so the line closes the user's words
// under implication: +vfp4 brings +fp16 and the vfp4 d16 and single
// precision words after it (USER), and Kairo contracts there.
// LLVM's fp16 is part of VFPv4: -fp16 after +vfp4 takes vfp4 back out,
// the line says so with -vfp4 (NOFP16), and Kairo does not contract.
// With no feature words the line is clang's own and gets none (DEFN).

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-armv7-linux-musl
// RUN: %kairo %s --print-clang-args --target=armv7-linux-musleabihf --mfeatures=+vfp4 | %FileCheck %s --check-prefix=USER
// RUN: %kairo %s --print-clang-args --target=armv7-linux-musleabihf --mfeatures=+vfp4,-fp16 | %FileCheck %s --check-prefix=NOFP16
// RUN: %kairo %s --print-clang-args --target=armv7-linux-musleabihf | %FileCheck %s --check-prefix=DEFN

// USER:      -ffp-contract=on
// USER-SAME: -target-feature +vfp4{{ }}
// USER-SAME: -target-feature +fp16
// USER-SAME: -target-feature +vfp4d16{{ }}
// USER-SAME: -target-feature +vfp4d16sp
// USER-SAME: -target-feature +vfp4sp

// NOFP16:      -ffp-contract=off
// NOFP16-SAME: -target-feature +vfp4 -target-feature -fp16
// NOFP16-SAME: -target-feature -vfp4{{ |$}}
// NOFP16-NOT:  -target-feature +vfp4

// DEFN:     -ffp-contract=off
// DEFN-NOT: +vfp4
// DEFN-NOT: +fp16
