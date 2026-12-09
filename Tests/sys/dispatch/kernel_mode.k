// With --kernel-mode the vector registers are off: a program using sys::text
// takes the scalar forms and imports no per-level copy, on x86-64 and i686.
// sys::simd, whose every primitive passes a lane vector by value, does not
// exist there on x86-64, and says why; i686's kernel mode keeps it.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --kernel-mode -A SC392 --sys-dir %t.sys --target x86_64-unknown-none-elf %S/lib/use_text.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --kernel-mode -A SC392 --sys-dir %t.sys --target i686-unknown-none-elf %S/lib/use_text.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --kernel-mode -A SC392 --sys-dir %t.sys --target i686-unknown-none-elf %S/lib/use_simd_only.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: not %kairo --type-check-only --kernel-mode -A SC392 --sys-dir %t.sys --target x86_64-unknown-none-elf %S/lib/use_simd_only.k 2>&1 | %FileCheck --check-prefix=LOST %s
// CLEAN-NOT: {{error|warning}}
// LOST: simd.k:{{[0-9]+}}:{{[0-9]+}}: error [R010E]: "simd does not exist with the vector registers off (x86-64 --kernel-mode): a lane vector cannot be passed by value there"
// LOST-NOT: error
