// The first archive or shared library on the line to define a symbol is the one
// the program gets, and an object's definition wins over both. In a program with
// a handler or a global allocator the lazy objects go ahead of the first shared
// library that has a Kairo runtime, without changing that; any other link keeps
// the line's order.

ffi "c" {
    fn f() -> i32
    fn g() -> i32
    fn h() -> i32
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return unsafe (f() * 100 + g() * 10 + h())
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-gnu, default-sysroot, system-linux, host-x86_64, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int f(void) { return 1; }\n' > %t.d/a.c
// RUN: printf 'int f(void) { return 7; }\nint g(void) { return 2; }\nint h(void) { return 7; }\nvoid kairo_rt_signal(void) {}\n' > %t.d/x.c
// RUN: printf 'int g(void) { return 7; }\n' > %t.d/b.c
// RUN: printf 'int h(void) { return 3; }\n' > %t.d/c.c
// RUN: cd %t.d && %kcc --target=x86_64-linux-gnu -c a.c && %kcc --target=x86_64-linux-gnu -c b.c && %kcc --target=x86_64-linux-gnu -c c.c
// RUN: cd %t.d && %llvm-ar rcs a.a a.o && %llvm-ar rcs b.a b.o
// RUN: %kcc --target=x86_64-linux-gnu -shared -nostdlib %t.d/x.c -o %t.d/x.so
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %t.d/a.a %t.d/x.so %t.d/b.a %t.d/c.o %s -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=PLAN
// PLAN: {{[^ ]*}}a.a {{[^ ]*}}c.o {{[^ ]*}}object_input_order_run.o --start-lib '<kairo-library>/*.o' --end-lib {{[^ ]*}}x.so {{[^ ]*}}b.a

// RUN: %kcc --target=x86_64-linux-gnu -shared -nostdlib %t.d/b.c -o %t.d/y.so
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %t.d/a.a %t.d/y.so %t.d/b.a %t.d/c.o %s -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=NORUNTIME
// NORUNTIME: {{[^ ]*}}a.a {{[^ ]*}}y.so {{[^ ]*}}b.a {{[^ ]*}}c.o {{[^ ]*}}object_input_order_run.o --start-lib '<kairo-library>/*.o' --end-lib

// RUN: printf 'fn main() -> i32 {\n    return 0\n}\n' > %t.d/plain.k
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %t.d/a.a %t.d/x.so %t.d/b.a %t.d/c.o %t.d/plain.k -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=PLAIN
// PLAIN: {{[^ ]*}}a.a {{[^ ]*}}x.so {{[^ ]*}}b.a {{[^ ]*}}c.o {{[^ ]*}}plain.o --start-lib '<kairo-library>/*.o' --end-lib

// The define says there is a handler or an allocator somewhere in the program.
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ %t.d/x.so %t.d/plain.k -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OWN
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu -D__KAIRO_GLOBAL_ALLOCATOR_SET__ %t.d/x.so %t.d/plain.k -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OWN
// OWN: {{[^ ]*}}plain.o --start-lib '<kairo-library>/*.o' --end-lib {{[^ ]*}}x.so

// With no shared library the order is the line's.
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %t.d/a.a %t.d/b.a %t.d/c.o %s -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=STATIC
// STATIC: {{[^ ]*}}a.a {{[^ ]*}}b.a {{[^ ]*}}c.o {{[^ ]*}}object_input_order_run.o --start-lib '<kairo-library>/*.o' --end-lib

// RUN: %kairo --target=x86_64-linux-gnu %s %t.d/a.a %t.d/x.so %t.d/b.a %t.d/c.o --no-builtins --no-syslib --no-stdlib -o %t.d/a.exe
// RUN: { %t.d/a.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: status 123
