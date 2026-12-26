// A C++ file that includes this one calls each `ffi "c"` function with the
// Kairo record. For one C defines, the call that is made is the one C makes: a
// class with a constructor comes back in a register, not through a pointer the
// caller passes, which is how the Microsoft C++ ABI returns it. One defined here
// is called by its own name in its namespace; the C symbol is for C.

pub struct Pair {
    pub var a: i32
    pub var b: i32

    pub fn Pair(self, a: i32, b: i32) {
        self.a = a
        self.b = b
    }
}

pub struct Plain {
    pub var a: i32
    pub var b: i32
}

pub ffi "c" fn c_pair(a: i32) -> Pair
pub ffi "c" fn c_plain(a: i32) -> Plain
pub ffi "c" fn k_pair(a: i32) -> Pair {
    return Pair(a, a + 1)
}

pub fn call(f: unsafe fn(i32) -> Pair) -> i32 {
    return f(3).b
}

// CHECK-LABEL: define {{.*}}use
// CHECK: call i64 @c_pair(i32
// CHECK: call i64 @c_plain(i32
// CHECK: call void @"?k_pair@cxx_caller@@{{.*}}sret

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kcc --target=x86_64-windows-msvc -Wno-return-type-c-linkage -O1 -S -emit-llvm %S/inputs/cxx_caller.cc -o %t.d/m.ll
// RUN: %FileCheck %s --input-file=%t.d/m.ll
// RUN: %kcc --target=x86_64-windows-msvc -Wno-return-type-c-linkage -O0 -c %S/inputs/cxx_caller.cc -o %t.d/m.o
// RUN: %bundled_clang --target=x86_64-windows-msvc -std=c17 -c %S/inputs/cxx_callee.c -o %t.d/c.obj
// RUN: %kcc --target=x86_64-windows-msvc -Wno-return-type-c-linkage -O1 %S/inputs/cxx_caller.cc %t.d/c.obj -o %t.d/m.exe
// RUN: %if wine %{ %wine %t.d/m.exe %}
