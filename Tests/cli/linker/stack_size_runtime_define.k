// The runtime's C sources (the start code among them) are compiled with the
// same __KAIRO_STACK_SIZE__ the Kairo files see; --verbose logs the words.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, host-x86_64, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target x86_64-linux-musl -v -o %t.d/def --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=DEF
// DEF: runtime compile words:{{.*}} -D__KAIRO_STACK_SIZE__=8388608
// RUN: %kairo %s --target x86_64-linux-musl -v --stack-size=3M -o %t.d/big --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=BIG
// BIG: runtime compile words:{{.*}} -D__KAIRO_STACK_SIZE__=3145728
