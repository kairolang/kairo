// An ABI that is valid only without an FPU keeps the target's type facts: C's
// `long double` is f128 on AArch64, whatever --mabi says.

import std::ctypes::longdouble

fn same_type(p: *f128) -> *longdouble {
    return p
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --freestanding --target=aarch64-none-elf --mabi aapcs-soft --mfeatures=-fp-armv8,-neon
// RUN: %kairo %s --type-check-only --freestanding --target=aarch64-none-elf --mabi aapcs-soft --march=armv8-a+nofp
