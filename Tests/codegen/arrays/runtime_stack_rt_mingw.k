// A runtime array links for MinGW, whose linker driver has no --start-lib:
// the stack limit's object reaches the link in an archive, with a cache
// directory and without one. A program with no runtime array takes nothing
// from it, and no link warns about a missing library archive.

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

eval if defined!(WITH_ARRAY) {
    fn work(n: usize) -> i32 {
        var a: [u8; n]
        a[n - 1] = 3
        return a[n - 1]
    }
} else {
    fn work(n: usize) -> i32 {
        return n as i32
    }
}

fn main() -> i32 {
    return work(len_of(16))
}

// ARGS-NOT: warning
// ARGS: /libkairo-lazy.a

// WITH-DAG: T __kairo_stack_slow
// WITH-DAG: __kairo_stack_low

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -DWITH_ARRAY --target=x86_64-windows-gnu --print-ld-args -o %t.d/a.exe 2>&1 | %FileCheck %s --check-prefix=ARGS
// RUN: %kairo %s -DWITH_ARRAY --target=x86_64-windows-gnu -o %t.d/a.exe
// RUN: %nm %t.d/a.exe | %FileCheck %s --check-prefix=WITH
// RUN: %kairo %s -DWITH_ARRAY --target=x86_64-windows-gnu -o %t.d/b.exe --cache-dir %t.d/c
// RUN: %nm %t.d/b.exe | %FileCheck %s --check-prefix=WITH
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t.d/n.exe --cache-dir %t.d/n
// RUN: %nm %t.d/n.exe | not grep __kairo_stack_slow
