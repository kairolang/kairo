// The methods of an `atomic T` of 1, 2, 4 and 8 bytes are inline code on every
// target, as its operators are, and the call names neither a function of a
// library nor the declaration it was resolved against.

pub struct Cell {
    var a: atomic u8
    var b: atomic i16
    var c: atomic u32
    var d: atomic i64
    var e: atomic f64
    var p: atomic unsafe *i32
}

pub fn update(s: *Cell) -> i64 {
    var want: i64 = 1
    s->a.fetch_add(1)
    s->b.fetch_sub(1, .Relaxed)
    s->c.fetch_or(4)
    s->d.fetch_max(5)
    s->d.compare_exchange(&want, 9)
    s->d.compare_exchange_weak(&want, 9, .Release)
    s->e.fetch_add(1.5)
    s->p.fetch_add(1)
    return s->d.swap(3) + s->c.load() + s->b.load(.Acquire) + s->a.fetch_min(2)
}

pub fn put(s: *Cell, v: i64) {
    s->a.store(1)
    s->b.store(2, .Release)
    s->c.store(3)
    s->d.store(v)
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
// RUN: %if sysroot-armv7-linux-musl %{ %kairo %s -c --target=armv7-linux-musl -o %t.d/armv7.o --cache-dir %t.d/c && %nm -u %t.d/armv7.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo %s -c --target=aarch64-linux-musl -o %t.d/a64.o --cache-dir %t.d/c && %nm -u %t.d/a64.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-wasm32-wasi %{ %kairo %s -c --target=wasm32-wasi -o %t.d/wasm.o --cache-dir %t.d/c && %nm -u %t.d/wasm.o | %FileCheck %s --allow-empty %}
// CHECK-NOT: __atomic_
// CHECK-NOT: __sync_
// CHECK-NOT: 6Atomic
