// A wasm32 link reserves 1 MiB of shadow stack (-z stack-size=), --stack-size
// instead when given, and --wasm-stack-size over both. The size must be
// 16-byte aligned.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-wasm32-wasi
// RUN: %kairo %s --target=wasm32-wasi --print-ld-args | %FileCheck %s --check-prefix=DEF
// DEF: -z stack-size=1048576
// RUN: %kairo %s --target=wasm32-wasi --print-ld-args --stack-size=256K | %FileCheck %s --check-prefix=OVR
// OVR: -z stack-size=262144
// RUN: %kairo %s --target=wasm32-wasi --print-ld-args --stack-size=2M --wasm-stack-size=131072 | %FileCheck %s --check-prefix=WSZ --implicit-check-not=stack-size=2097152
// WSZ: -z stack-size=131072
// RUN: { %kairo %s --target=wasm32-wasi --print-ld-args --stack-size=4097 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: error [L002E]: --stack-size=4097 is not 16-byte aligned
