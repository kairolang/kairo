// `@destroy` and `@free` of a null pointer do nothing, with or without
// `in: A`: no destructor runs and the allocator is not called. A non-null
// pointer is still destroyed once and freed to its allocator.

import builtin::base::alloc::*
import std::io::println

static a_freed: i32 = 0

class A {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        a_freed += 1
        System::free(ptr, size, align)
    }
}

static dtors: i32 = 0

class Box {
    pub var v: i32
    pub fn Box(self, v: i32) {
        self.v = v
    }

    @move fn Box(self, other: Self) = default
    fn op finally(self) {
        dtors += 1
    }
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn main() -> i32 {
    var n: unsafe *Box = &null
    unsafe {
        @destroy (n as *Box)
        @destroy(in: A) (n as *Box)
        @free (n as *Box)
        @free(in: A) (n as *Box)
    }

    check(dtors == 0 && a_freed == 0, "null: no destructor, no free")

    var *a = @create(in: A) Box(1)
    @destroy(in: A) a
    check(dtors == 1 && a_freed == 1, "non-null: destroyed and freed once")

    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
