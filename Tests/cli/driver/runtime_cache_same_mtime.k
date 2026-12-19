// The runtime cache keys a runtime source by its bytes: a changed file
// copied over the old one with the old one's size and mtime (as a staged
// tree is copied, mtimes kept) still misses, and the object built from the
// new source links and runs. The os root is a copy under %t, reached
// through --os-dir.

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.c %t.lib %t.new && mkdir -p %t.c %t.lib %t.new
// RUN: cp -RL %S/../../../Lib/os %t.lib/os
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=HIT
// MISS:     runtime cache miss: {{.*}}/rt/free_start-
// MISS-NOT: runtime cache hit: {{.*}}/rt/free_start-
// HIT:      runtime cache hit: {{.*}}/rt/free_start-
// HIT-NOT:  runtime cache miss: {{.*}}/rt/free_start-

// One byte changed, same size; the copy keeps the old file's mtime.
// RUN: sed '0,/the/s//THE/' %t.lib/os/include/free_start.c > %t.new/free_start.c
// RUN: not cmp -s %t.lib/os/include/free_start.c %t.new/free_start.c
// RUN: test $(stat -c %%s %t.lib/os/include/free_start.c) -eq $(stat -c %%s %t.new/free_start.c)
// RUN: touch -r %t.lib/os/include/free_start.c %t.new/free_start.c
// RUN: cp -p %t.new/free_start.c %t.lib/os/include/free_start.c
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: rm -f %t.exe
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=HIT
// RUN: %t.exe; test $? -eq 3
