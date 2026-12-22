// The standalone kld picks an lld flavor itself, from the input's magic else the
// host's linker, and never prints lld's generic-driver text.
// REQUIRES: kld

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// A Windows host's flavor is lld-link, which spells it -help.
// RUN: { $(dirname %kairo_bin)/kld %if host-windows %{-help%} %else %{--help%} 2>&1 || true; } | %FileCheck %s --check-prefix=HELP
// HELP-NOT: generic driver
// HELP: USAGE:
// RUN: printf '\000asm\001\000\000\000' > %t.wasm
// RUN: { $(dirname %kairo_bin)/kld %t.wasm -o %t.out 2>&1 || true; } | %FileCheck %s --check-prefix=WASM
// WASM-NOT: generic driver
// WASM: not a relocatable wasm file
// RUN: $(dirname %kairo_bin)/kld -flavor gnu --version | %FileCheck %s --check-prefix=FL
// FL: LLD
