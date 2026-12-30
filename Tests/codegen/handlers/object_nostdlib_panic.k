// A link with no C library takes the panic site tables without their lock, whose
// functions are the C library's: an object that panics and catches it links.

struct Zero {
    var at: i32
}

fn doubled(x: i32) panic(Zero) -> i32 {
    if x == 0 {
        panic Zero { at: 0 }
    }

    return 2 * x
}

@export("add")
ffi "c" fn add(a: i32, b: i32) -> i32 {
    return try doubled(a + b) catch e: Zero => e.at
}

// CHECK: T add

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-musl, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int add(int, int);\nvoid _start(void) { for (;;) add(1, 2); }\n' > %t.d/start.c
// RUN: %kcc --target=x86_64-linux-musl -c %s -o %t.d/add.o
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc --target=x86_64-linux-musl -nostdlib -static -ffreestanding %t.d/start.c %t.d/add.o -o %t.d/a.exe
// RUN: %nm %t.d/a.exe | %FileCheck %s --implicit-check-not=pthread_ --implicit-check-not=" U "
