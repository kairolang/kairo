// Every operation on an `atomic T` of 1, 2, 4 and 8 bytes is inline code, also
// where a plain i64 is aligned to 4: the object asks for no library function.

pub struct Cell {
    var a: atomic u8
    var b: atomic i16
    var c: atomic u32
    var d: atomic i64
    var e: atomic f64
}

pub fn update(s: *Cell) -> i64 {
    s->a += 1
    s->b -= 1
    s->c |= 4
    s->d += 5
    s->d ^= 1
    s->d *= 3
    s->e += 1.5
    ++s->d
    return s->d + s->c + s->b + s->a
}

pub fn put(s: *Cell, v: i64) {
    s->a = 1
    s->b = 2
    s->c = 3
    s->d = v
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -c --target=i686-unknown-none-elf --freestanding -o %t.d/i686.o --cache-dir %t.d/c
// RUN: %nm -u %t.d/i686.o | %FileCheck %s --allow-empty
// RUN: %kairo %s -c --target=x86_64-unknown-none-elf --freestanding -o %t.d/x64.o --cache-dir %t.d/c
// RUN: %nm -u %t.d/x64.o | %FileCheck %s --allow-empty
// RUN: %kairo %s -c --target=riscv64-unknown-none-elf --freestanding -o %t.d/rv64.o --cache-dir %t.d/c
// RUN: %nm -u %t.d/rv64.o | %FileCheck %s --allow-empty
// RUN: %if sysroot-i686-linux-musl %{ %kairo %s -c --target=i686-linux-musl -o %t.d/i686l.o --cache-dir %t.d/c && %nm -u %t.d/i686l.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-armv7-linux-musl %{ %kairo %s -c --target=armv7-linux-musl -o %t.d/armv7.o --cache-dir %t.d/c && %nm -u %t.d/armv7.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo %s -c --target=aarch64-linux-musl -o %t.d/a64.o --cache-dir %t.d/c && %nm -u %t.d/a64.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-wasm32-wasi %{ %kairo %s -c --target=wasm32-wasi -o %t.d/wasm.o --cache-dir %t.d/c && %nm -u %t.d/wasm.o | %FileCheck %s --allow-empty %}
// CHECK-NOT: __atomic_
// CHECK-NOT: __sync_
// RUN: %kairo %s --print-ir-no-deps --cache-dir %t.d/c | %FileCheck %s --check-prefix=CXX
// CXX: __kairo_atomic<unsigned char> a
