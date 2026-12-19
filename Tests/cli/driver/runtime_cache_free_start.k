// The os layer's start code is a runtime object on a hosted target too
// (Linux under --freestanding): an edit to it misses the runtime cache, so
// the link never takes the object built from the old source. The os root is
// a copy under %t, reached through --os-dir.

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

fn main() -> i32 { return 3 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.c %t.lib && mkdir -p %t.c %t.lib
// RUN: cp -RL %S/../../../Lib/os %t.lib/os
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=HIT
// MISS:     runtime cache miss: {{.*}}/rt/free_start-
// MISS-NOT: runtime cache hit: {{.*}}/rt/free_start-
// HIT:      runtime cache hit: {{.*}}/rt/free_start-
// HIT-NOT:  runtime cache miss: {{.*}}/rt/free_start-

// An edit to the start code misses, and the new object links and runs.
// RUN: echo '/* edited */' >> %t.lib/os/include/free_start.c
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: rm -f %t.exe
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=HIT
// RUN: %t.exe; test $? -eq 3

// So does an edit to a header it includes.
// RUN: echo '/* edited */' >> %t.lib/os/include/start_tls.h
// RUN: env KAIRO_CACHE_DIR=%t.c KAIRO_NO_CACHE=0 %kairo_bin --error-format=basic --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --os-dir=%t.lib/os %s -o %t.exe -v 2>&1 | %FileCheck %s --check-prefix=MISS
