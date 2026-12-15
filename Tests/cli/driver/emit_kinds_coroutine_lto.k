// --emit with several kinds and -o links at -O3, thin LTO: the objects of the
// link are bitcode, and the asm written beside the executable is no input of
// it, so it is built by the whole pipeline. From the LTO pre-link pipeline its
// coroutines were never lowered and selection aborted on llvm.coro.*.
// Every order of the kinds, and three of them, write what was asked.

fn count(n: i64) -> yield i64 {
    for var i: i64 = 0; i < n; ++i {
        yield i
    }
}

fn main() -> i32 {
    var s: i64 = 0
    for x in count(4) {
        s += x
    }

    return s as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O3 --emit llvm-ir,asm -o %t.d/a/app 2>&1 | %FileCheck %s --check-prefix=IRASM -DDIR=%t.d/a
// IRASM-DAG: kairo: wrote [[DIR]]/app.ll
// IRASM-DAG: kairo: wrote [[DIR]]/app.s
// RUN: %FileCheck %s --input-file=%t.d/a/app.s --check-prefix=ASM
// ASM: main
// RUN: %t.d/a/app; test $? -eq 6

// RUN: %kairo %s -O3 --emit asm,llvm-ir -o %t.d/b/app
// RUN: test -s %t.d/b/app.s
// RUN: test -s %t.d/b/app.ll
// RUN: %t.d/b/app; test $? -eq 6

// RUN: %kairo %s -O3 --emit llvm-ir,asm,obj -o %t.d/c/app
// RUN: test -s %t.d/c/app.s
// RUN: test -s %t.d/c/app.ll
// RUN: test -s %t.d/c/app.o
// RUN: %t.d/c/app; test $? -eq 6
