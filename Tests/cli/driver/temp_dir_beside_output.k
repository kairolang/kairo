// With no temporary directory at all (TMPDIR, /tmp and /var/tmp read-only) the
// temporary files go beside the output, and are gone when the run ends, after
// a failure too. When that directory takes none either, the error names every
// directory tried

@export("kmain")
pub fn kmain() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: bwrap, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/link %t.d/obj %t.d/stdin %t.d/image %t.d/bad %t.d/ro
// RUN: echo 'fn main() -> i32 { return 0 }' > %t.d/main.k
// RUN: echo 'fn main() -> i32 { return missing }' > %t.d/broken.k
// RUN: printf 'ffi "c" fn nowhere() -> i32\nfn main() -> i32 { return unsafe nowhere() }\n' > %t.d/undefined.k
// RUN: cd %t.d/link && %no_tmp env TMPDIR=/tmp %kairo %t.d/main.k -o a
// RUN: cd %t.d/obj && %no_tmp env TMPDIR=/tmp %kairo -c %t.d/main.k
// RUN: cd %t.d/stdin && %no_tmp env TMPDIR=/tmp %kairo -x kairo - -o a < %t.d/main.k
// RUN: %no_tmp env TMPDIR=/tmp %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain -o %t.d/image/a
// RUN: test "$(ls -A %t.d/link)" = a
// RUN: test "$(ls -A %t.d/obj)" = main.o
// RUN: test "$(ls -A %t.d/stdin)" = a
// RUN: test "$(ls -A %t.d/image)" = a

// RUN: not %no_tmp env TMPDIR=/tmp %kairo %t.d/broken.k -o %t.d/bad/a
// RUN: not %no_tmp env TMPDIR=/tmp %kairo %t.d/undefined.k -o %t.d/bad/a
// RUN: test -z "$(ls -A %t.d/bad)"

// RUN: { %no_tmp --ro-bind %t.d/ro %t.d/ro env TMPDIR=/tmp %kairo %t.d/main.k -o %t.d/ro/a 2>&1 || true; } | %FileCheck %s -DDIR=%t.d/ro
// CHECK: [L004F]: cannot create a temporary directory for object files (tried /tmp, /var/tmp, [[DIR]])
