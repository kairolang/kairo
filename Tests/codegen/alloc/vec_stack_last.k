// Reading the last element of a vector with a run-time length (`v[v.size() -
// 1]`, `last()`) is a step back from a run-time index. It leaves the vector
// in the function's frame (vec-stack, Optimize/VecStack.k), also when the
// vector is empty, holds one element, or has grown past the frame block.

import std::io::println

@no_inline
fn by_index(n: i32) -> i32 {
    var v: [i32] = [100]
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
    }

    return v[v.size() - 1]
}

@no_inline
fn by_last(n: i32) -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < n; ++i {
        v.push(i + 1)
    }

    var *p? = v.last()
    return if p != &null => *p else => -1
}

@no_inline
fn running(n: i32) -> i32 {
    var v: [i32] = [1, 1]
    for var i: i32 = 0; i < n; ++i {
        v.push((v[v.size() - 1] + v[v.size() - 2]) % 1000)
    }

    return v[v.size() - 1]
}

fn main() -> i32 {
    println(f"by_index {by_index(0)} {by_index(3)} {by_index(50)}")
    println(f"by_last {by_last(0)} {by_last(1)} {by_last(3)} {by_last(50)}")
    println(f"running {running(0)} {running(5)} {running(40)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/vec_stack_last.ll
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe && %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 --disable-kairo-pass=vec-stack -o %t.exe && %t.exe | %FileCheck %s

// IR-LABEL: define {{.*}}@_ZN14vec_stack_last8by_indexEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// IR-LABEL: define {{.*}}@_ZN14vec_stack_last7by_lastEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// IR-LABEL: define {{.*}}@_ZN14vec_stack_last7runningEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// CHECK: by_index 100 2 49
// CHECK-NEXT: by_last -1 1 3 50
// CHECK-NEXT: running 1 13 296
