// A sanitizer's check reports the line it stands on, which the object holds
// without debug information too. A function that moves down a line compiles its
// file again; without a sanitizer, or with a word of clang's that only turns
// something off or sets the relocation model, its object is reused

fn main(argc: i32) -> i32 {
    var x: [i32; 2] = [1, 2]
    var *p = &x[0]
    var unsafe *q = unsafe (p as unsafe *i32)
    return unsafe *(q + (argc as usize))
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp %s %t.d/lines.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/lines.k -v -c -o %t.d/a.o --cache-dir %t.d/c --cxx-flags=-fsanitize=null 2>&1 | %FileCheck %s --check-prefix=NEW
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/lines.k -v -c -o %t.d/b.o --cache-dir %t.d/c --cxx-flags=-fPIC,-fno-builtin 2>&1 | %FileCheck %s --check-prefix=NEW
// RUN: echo > %t.d/lines.k && cat %s >> %t.d/lines.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/lines.k -v -c -o %t.d/a.o --cache-dir %t.d/c --cxx-flags=-fsanitize=null 2>&1 | %FileCheck %s --check-prefix=NEW
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/lines.k -v -c -o %t.d/a.o --cache-dir %t.d/c --cxx-flags=-fsanitize=null 2>&1 | %FileCheck %s --check-prefix=SAME
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/lines.k -v -c -o %t.d/b.o --cache-dir %t.d/c --cxx-flags=-fPIC,-fno-builtin 2>&1 | %FileCheck %s --check-prefix=SAME
// NEW: incremental: compiling {{.*}}lines (
// SAME: incremental: reused {{.*}}lines
