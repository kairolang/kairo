// An invalid --progress value and an unwritable --emit-ast-bin file each get a
// code that names the cause: U003E for a bad flag value, U023F for a failed
// output write.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo --progress=sometimes --type-check-only %s || true; } 2>&1 | %FileCheck %s --check-prefix=PROG
// PROG: error [U003E]: invalid --progress value 'sometimes'
// RUN: { %kairo --emit-ast-bin=%t.d/no/such/dir/out.bin --type-check-only %s || true; } 2>&1 | %FileCheck %s --check-prefix=ASTBIN
// ASTBIN: [U023F]: cannot write
