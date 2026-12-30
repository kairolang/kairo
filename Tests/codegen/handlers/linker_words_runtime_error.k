// A linker script that includes another can name an object the driver does not
// read, so the link is offered runtime files no input is known to call. One of
// those that does not compile is left out: this C program needs none. The same
// file is an error when an input calls it, here a Kairo object with an index
// check.

// with no os layer a check with no handler to end in traps, and calls nothing
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

@export("util_at")
ffi "c" fn util_at(i: usize) -> i32 {
    var a: [i32; 4] = [1, 2, 3, 4]
    return a[i]
}

// CHECK: check_fail.c{{.*}}error: {{.*}}not for this test

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/L
// RUN: cp -r %S/../../../Lib/builtin %S/../../../Lib/rt %t.d/L
// RUN: echo '#error not for this test' >> %t.d/L/rt/check_fail.c
// RUN: %kcc -c %S/inputs/dash_l_plain.c -o %t.d/plain.o
// RUN: echo 'INPUT(%t.d/plain.o)' > %t.d/inner.ld && echo 'INCLUDE %t.d/inner.ld' > %t.d/words.ld
// RUN: %kcc %S/inputs/dash_l_plain_main.c -Wl,%t.d/words.ld -Xkairo --builtins-dir=%t.d/L/builtin -o %t.d/a.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: error
// RUN: %t.d/a.exe
// DEFINE: %{bare} = --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions
// RUN: %kairo %s %{bare} -c --emit-scope=inputs -o %t.d/util.o --cache-dir %t.d/c
// RUN: { %kairo %t.d/util.o %{bare} --builtins-dir=%t.d/L/builtin --linker-arg=%t.d/words.ld -o %t.d/b.elf 2>&1 || true; } | %FileCheck %s
