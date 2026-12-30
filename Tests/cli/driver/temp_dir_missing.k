// A TMPDIR that does not exist, or that cannot be written, is passed over for
// the next temporary directory: a link, a -c run, a source on standard input
// and an --image link's script all go on. Nothing is left beside the output

@export("kmain")
pub fn kmain() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/link %t.d/obj %t.d/stdin %t.d/image %t.d/ro && chmod 555 %t.d/ro
// RUN: echo 'fn main() -> i32 { return 0 }' > %t.d/main.k
// RUN: cd %t.d/link && env TMPDIR=%t.d/absent %kairo %t.d/main.k -o a
// RUN: env TMPDIR=%t.d/ro %kairo %t.d/main.k -o %t.d/link/a
// RUN: cd %t.d/obj && env TMPDIR=%t.d/absent %kairo -c %t.d/main.k -o main.o
// RUN: cd %t.d/stdin && env TMPDIR=%t.d/absent %kairo -x kairo - -o a < %t.d/main.k
// RUN: env TMPDIR=%t.d/absent %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain -o %t.d/image/a
// RUN: test "$(ls -A %t.d/link)" = a
// RUN: test "$(ls -A %t.d/obj)" = main.o
// RUN: test "$(ls -A %t.d/stdin)" = a
// RUN: test "$(ls -A %t.d/image)" = a
// RUN: test ! -e %t.d/absent
