// partition_point, a member of `extend <T> Slice<T>`, called on a receiver
// whose type depends on a generic parameter: a `[T;]` parameter of a generic
// function, a `Slice<T>` parameter, and a `[T;]` field of a generic class,
// with a function value and a closure as the predicate.

import std::io::println

fn below(p: *const u64) -> bool {
    return *p < 3
}

class <T> Window {
    pub var s: [T;]

    fn Window(self, s: [T;]) {
        self.s = s
    }

    fn split(self, pred: fn(*const T) -> bool) -> usize {
        return self.s.partition_point(pred)
    }
}

fn <T> on_view(s: [T;], pred: fn(*const T) -> bool) -> usize {
    return s.partition_point(pred)
}

fn <T> on_slice(s: Slice<T>, pred: fn(*const T) -> bool) -> usize {
    return s.partition_point(pred)
}

fn <T> on_closure(s: [T;]) -> usize {
    return s.partition_point(fn (p: *const T) -> bool { return p != &null })
}

fn main() -> i32 {
    var a: [u64; 5]      = [1, 2, 3, 4, 5]
    var p: unsafe *u64 = &null
    unsafe {
        p = &a[0] as unsafe *u64
    }

    var w = Window<u64>(Slice<u64>(p, 5))
    println(f"field: {w.split(below)}")
    println(f"view: {on_view<u64>(Slice<u64>(p, 5), below)}")
    println(f"slice: {on_slice<u64>(Slice<u64>(p, 5), below)}")
    println(f"closure: {on_closure<u64>(Slice<u64>(p, 5))}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      field: 2
// CHECK-NEXT: view: 2
// CHECK-NEXT: slice: 2
// CHECK-NEXT: closure: 5
