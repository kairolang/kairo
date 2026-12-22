// The linker script --image writes is a temporary file: a run that renders the
// link without running it (--print-ld-args, --print-jobs) removes it too.

@export("kmain")
pub fn kmain() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env TMPDIR=%t.d %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain --print-ld-args | %FileCheck %s
// RUN: env TMPDIR=%t.d %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain --print-jobs | %FileCheck %s
// CHECK: -T {{[^ ]*}}kairo-image-{{[0-9a-f]+}}.ld
// RUN: ls %t.d | %FileCheck %s --check-prefix=LEFT --allow-empty
// LEFT-NOT: kairo-image
