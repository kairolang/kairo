// An executable that takes no start code, no C library and no shared object
// has nothing for a loader to load: it links static and names no dynamic
// linker, on a dynamic root and on a root with no SYSROOT.toml alike.
// --dynamic-linker or a library to link keeps the dynamic link.

@export("_start")
fn start() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.root && mkdir -p %t.root
// RUN: %kairo %s --target=mips-linux-musl --sysroot=%t.root --freestanding --entry=_start --print-ld-args | %FileCheck %s --check-prefix=BARE --implicit-check-not=-dynamic-linker
// RUN: %kairo %s --target=mips-linux-musl --sysroot=%t.root --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --entry=_start --print-ld-args | %FileCheck %s --check-prefix=BARE --implicit-check-not=-dynamic-linker
// BARE: ld.lld {{.*}} -static
// RUN: %kairo %s --target=mips-linux-musl --sysroot=%t.root --freestanding --entry=_start --dynamic-linker=/lib/ld-own.so --print-ld-args | %FileCheck %s --check-prefix=DYN
// DYN: -dynamic-linker /lib/ld-own.so
// RUN: %kairo %s --target=mips-linux-musl --sysroot=%t.root --freestanding --entry=_start -lc --print-ld-args | %FileCheck %s --check-prefix=LIB
// LIB: -dynamic-linker /lib/ld-musl-mips.so.1
