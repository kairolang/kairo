// A static library that `-l` finds sets the global allocator: the program's
// own files are compiled to call it, as when the library is given by its path.

import builtin::base::alloc::*

ffi "c" fn lib_count() -> i32

fn main() -> i32 {
    var *p = @create i64(1i64)
    @destroy p
    return lib_count()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, llvm-ar
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/lib
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/inputs/dash_l_counting.k -c --emit-scope=inputs -o %t.d/lib.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/lib/libcounting.a %t.d/lib.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %t.d/lib/libcounting.a -o %t.d/path.exe --cache-dir %t.d/c
// RUN: %t.d/path.exe; test $? -eq 1
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -L %t.d/lib -l counting -o %t.d/a.exe --cache-dir %t.d/c
// RUN: %t.d/a.exe; test $? -eq 1
