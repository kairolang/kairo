// On armv7 the backend builds with the features Kairo's subtarget query
// sees. --mfeatures=+vfp4 gives the target a fused multiply-add, so Kairo
// contracts `a * b + c` and the backend emits vfma for f32 and f64 (FUSE),
// though the driver's default FPU words clear VFPv4 ahead of the user's.
// -fp16 after it takes VFPv4 back out (LLVM's fp16 is part of VFPv4):
// neither side fuses (SPLIT).

pub fn mac(a: f32, b: f32, c: f32) -> f32 { return a * b + c }

pub fn mac64(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-armv7-linux-musl
// RUN: rm -rf %t.fuse %t.split
// RUN: %kairo %s --emit=asm -O1 --target=armv7-linux-musleabihf --mfeatures=+vfp4 --cache-dir %t.fuse
// RUN: %FileCheck %s --check-prefix=FUSE < %t.fuse/contract_fma_arm_features.s
// RUN: %kairo %s --emit=asm -O1 --target=armv7-linux-musleabihf --mfeatures=+vfp4,-fp16 --cache-dir %t.split
// RUN: %FileCheck %s --check-prefix=SPLIT < %t.split/contract_fma_arm_features.s

// FUSE-LABEL: _ZN25contract_fma_arm_features3macEfff:
// FUSE:       vfma.f32
// FUSE-LABEL: _ZN25contract_fma_arm_features5mac64Eddd:
// FUSE:       vfma.f64

// SPLIT-NOT: vfma
