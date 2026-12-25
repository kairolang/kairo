// Under the bare flags a library that `-l` finds is asked what it calls as an
// object is: this one has an index check and defines nothing of the runtime.

ffi "c" fn util_at(i: usize) -> i32

fn main() -> i32 {
    return util_at(1)
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// CHECK: T util_at

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-ar, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '@export("util_at")\nffi "c" fn util_at(i: usize) -> i32 {\n    var a: [i32; 4] = [1, 2, 3, 4]\n    return a[i]\n}\n' > %t.d/util.k
// DEFINE: %{bare} = --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions
// RUN: %kairo %t.d/util.k %{bare} -c --emit-scope=inputs -o %t.d/util.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/libutil.a %t.d/util.o
// RUN: %kairo %s %{bare} -L %t.d -l util -o %t.d/a.elf --cache-dir %t.d/c
// RUN: %nm %t.d/a.elf | %FileCheck %s
