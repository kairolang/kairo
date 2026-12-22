// A link with no C library takes from the Kairo library only what its objects
// name. The runtime's crash object calls into the C library, so with no
// `@handler(signal)` it stays out. With one it comes in, and the link then needs
// the C functions it calls: from a C library, or from the program itself.

ffi "c" {
    pub fn add(a: i32, b: i32) -> i32 {
        return a + b
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-musl, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int add(int, int);\nvoid _start(void) { for (;;) add(1, 2); }\n' > %t.d/start.c
// RUN: %kcc --target=x86_64-linux-musl -c %s -o %t.d/add.o
// RUN: env KAIRO_NO_CACHE=0 %kcc --target=x86_64-linux-musl -nostdlib -static -ffreestanding %t.d/start.c %t.d/add.o -o %t.d/a.exe
// RUN: %nm %t.d/a.exe | %FileCheck %s --implicit-check-not=kairo_rt_crash --implicit-check-not=kairo_rt_signal
// CHECK: T add

// RUN: printf '@handler(signal)\n@no_warn(SC391W)\nfn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {\n    while true {}\n}\n' > %t.d/h.k
// RUN: %kcc --target=x86_64-linux-musl -c %t.d/h.k -o %t.d/h.o
// RUN: %kcc --target=x86_64-linux-musl -ffreestanding -c %t.d/start.c -o %t.d/start.o
// RUN: { env KAIRO_NO_CACHE=0 %kcc --target=x86_64-linux-musl -nostdlib -static %t.d/start.o %t.d/add.o %t.d/h.o -o %t.d/h.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOLIBC
// NOLIBC: error {{.*}}undefined symbol: sigaction
// RUN: printf 'int e;\nint *__errno_location(void) { return &e; }\nvoid abort(void) { for (;;) {} }\nvoid _Exit(int c) { for (;;) {} }\nint raise(int s) { return 0; }\nint sigaction(int s, const void *a, void *o) { return 0; }\nint sigaltstack(const void *a, void *o) { return 0; }\nint sigemptyset(void *s) { return 0; }\nint sigaddset(void *s, int n) { return 0; }\nint sigprocmask(int h, const void *a, void *o) { return 0; }\nlong write(int f, const void *b, unsigned long n) { return n; }\n' > %t.d/libc.c
// RUN: %kcc --target=x86_64-linux-musl -ffreestanding -fno-builtin -c %t.d/libc.c -o %t.d/libc.o
// RUN: env KAIRO_NO_CACHE=0 %kcc --target=x86_64-linux-musl -nostdlib -static %t.d/start.o %t.d/add.o %t.d/h.o %t.d/libc.o -o %t.d/h.exe
// RUN: %nm %t.d/h.exe | %FileCheck %s --check-prefix=OWN
// OWN-DAG: T kairo_rt_signal
// OWN-DAG: T kairo_signal_handler
