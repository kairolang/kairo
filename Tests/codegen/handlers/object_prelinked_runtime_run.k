// An archive may hold a runtime copy of its own, in a member linked with -r. That
// copy serves the program, behind a shared library with no runtime too: the lazy
// objects stay last and bring no second one, with a handler or without.

ffi "c" {
    fn b_func(a: i32) -> i32
    fn x_func() -> i32
}

fn main() -> i32 {
    var n = unsafe (b_func(1)) + unsafe (x_func())
    if n == 777 {
        crash!("main")
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, system-linux, llvm-ar, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int x_func(void) { return 3; }\n' > %t.d/x.c
// RUN: printf 'ffi "c" {\n    pub fn b_func(a: i32) -> i32 {\n        if a == 12345 { crash!("b") }\n        return a + 1\n    }\n}\n' > %t.d/b.k
// RUN: cd %t.d && %kcc -c %s -o main.o && %kcc -c b.k -o b.o && %kcc -shared -nostdlib x.c -o x.so
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kcc -nostdlib -no-pie -Wl,-r b.o -o b.r.o
// RUN: %nm %t.d/b.r.o | %FileCheck %s --check-prefix=HELD
// HELD: T kairo_rt_crash
// RUN: cd %t.d && %llvm-ar rcs libb.a b.r.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/main.o %t.d/x.so %t.d/libb.a -o %t.d/a.exe
// RUN: { %t.d/a.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: status 5

// The same with a `@handler(signal)` in an object, and a member linked for one.
// The second library names the runtime's symbol and does not define it.
// RUN: printf 'ffi "c" import "stdlib.h"\nffi "c" import "unistd.h"\nffi "c" {\n    fn b_func(a: i32) -> i32\n    fn x_func() -> i32\n}\n@handler(signal)\n@no_warn(SC391W)\nfn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {\n    unsafe {\n        _Exit(8)\n    }\n}\nfn main() -> i32 {\n    var n         = unsafe (b_func(1)) + unsafe (x_func()) - 5\n    var unsafe *p = unsafe ((unsafe (getpid()) as usize * n as usize) as unsafe *i32)\n    unsafe {\n        *p = 1\n    }\n    return 0\n}\n' > %t.d/sg.k
// RUN: printf 'int kairo_rt_signal(void);\nint x_func(void) { return 3; }\nint use(void) { return kairo_rt_signal(); }\n' > %t.d/u.c
// RUN: cd %t.d && %kcc -c sg.k -o sg.o && %kcc -shared -nostdlib u.c -o u.so
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kcc -Xkairo -D__KAIRO_SIGNAL_HANDLER_SET__ -nostdlib -no-pie -Wl,-r b.o -o bh.r.o
// RUN: cd %t.d && %llvm-ar rcs libh.a bh.r.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/sg.o %t.d/x.so %t.d/libh.a -o %t.d/sg.exe
// RUN: { %t.d/sg.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=FAULT
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/sg.o %t.d/u.so %t.d/libh.a -o %t.d/use.exe
// RUN: { %t.d/use.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=FAULT
// FAULT: status 8
