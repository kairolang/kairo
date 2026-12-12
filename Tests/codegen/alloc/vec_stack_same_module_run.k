// vec-stack (Optimize/VecStack.k) guards a vector's frees only where they
// are calls. This file sets the global allocator itself, so it defines the
// allocator's entry points, and its counting free, which ignores its
// pointer, is inlined into each vector's destructor ahead of the pass. A
// frame block would then be counted as freed with no call left to skip.
// The pass leaves a module that defines an allocator or vector-heap entry
// point alone: nothing here is placed, every count equals the build with
// the pass off, and frees equal allocs at exit.

import std::io::println

@align(64) static arena:    [u8; 65536]
static            top:      usize       = 0
static            allocs:   i32         = 0
static            frees:    i32         = 0
static            resizes:  i32         = 0
static            reallocs: i32         = 0
static            total_a:  i32         = 0
static            total_f:  i32         = 0

class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        allocs += 1
        total_a += 1
        var base = unsafe &arena[0] as usize
        var at   = (base + top + align - 1) & ~(align - 1)
        if at - base + size > 65536 {
            return &null
        }

        top = at - base + size
        return unsafe &arena[at - base]
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        var unsafe *p = Counting::alloc(size, align)
        if p != &null {
            unsafe {
                __builtin_set_mem(p, 0 as byte, size)
            }
        }

        return p
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        frees += 1
        total_f += 1
    }

    pub static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
        resizes += 1
        return false
    }

    pub static fn realloc(ptr:      unsafe *u8,
                          old_size: usize,
                          new_size: usize,
                          align:    usize) -> unsafe *u8 {
        reallocs += 1
        var unsafe *p = Counting::alloc(new_size, align)
        allocs -= 1
        total_a -= 1
        if p == &null {
            return &null
        }

        unsafe {
            __builtin_copy(
                p,
                ptr as unsafe *const u8,
                if old_size < new_size => old_size else => new_size,
            )
        }

        return p
    }
}

@set_global_allocator(Counting)

@no_inline
fn literal(a: i32, b: i32, c: i32) -> i32 {
    var v: [i32] = [a, b, c]
    return v[0] + v[1] * v[2]
}

@no_inline
fn pushes(a: i32) -> i32 {
    var v: [i32]
    v.push(a)
    v.push(a + 1)
    v.push(a + 2)
    var s: i32 = 0
    for *x in v {
        s += *x
    }

    return s
}

@no_inline
fn spills(n: i32) -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
    }

    return v[(n - 1) as usize] + (v.size() as i32)
}

fn reset() {
    allocs   = 0
    frees    = 0
    resizes  = 0
    reallocs = 0
}

fn report(const name: string, r: i32) {
    var a = allocs
    var f = frees
    var z = resizes
    var m = reallocs
    println(f"{name} {r} allocs {a} frees {f} resizes {z} reallocs {m}")
}

fn main() -> i32 {
    // println may keep a buffer for good: counted before the totals start
    println("same_module")
    total_a = 0
    total_f = 0
    reset()
    var r = literal(2, 3, 4)
    report("literal", r)
    reset()
    r = pushes(5)
    report("pushes", r)
    reset()
    r = spills(17)
    report("spills", r)
    var ta = total_a
    var tf = total_f
    println(f"exit allocs {ta} frees {tf}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2 %t.o3 %t.off2 %t.off3 %t.o0
// RUN: %kairo %s -O2 -o %t.exe && %t.exe > %t.o2
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 --disable-kairo-pass=vec-stack -o %t.exe && %t.exe > %t.off2
// RUN: rm -f %t.exe
// RUN: %kairo %s -O3 -o %t.exe && %t.exe > %t.o3
// RUN: rm -f %t.exe
// RUN: %kairo %s -O3 --disable-kairo-pass=vec-stack -o %t.exe && %t.exe > %t.off3
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe && %t.exe > %t.o0
// RUN: diff %t.off2 %t.o2
// RUN: diff %t.off3 %t.o3
// RUN: %FileCheck %s < %t.o2
// RUN: %FileCheck %s < %t.o3
// RUN: %FileCheck %s < %t.o0
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=NONE --implicit-check-not=kairo.vec.placed < %t.ir/vec_stack_same_module_run.ll

// CHECK:      literal 14 allocs
// CHECK-NEXT: pushes 18 allocs
// CHECK-NEXT: spills 33 allocs
// CHECK-NEXT: exit allocs [[N:[0-9]+]] frees [[N]]

// NONE: define {{.*}}@_ZN25vec_stack_same_module_run7literalEiii(
