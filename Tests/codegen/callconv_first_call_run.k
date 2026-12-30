// In a lazily bound shared library the first call of a function with a
// calling convention of its own is like every later one: what the caller
// keeps in a register across it (the counter of a push loop) and what the
// call passes in one (twelve words fill x86-64's set) both arrive.

import std::io::println

@preserve_none
@no_inline
priv fn <T> twelve(a: i64,
                   b: i64,
                   c: i64,
                   d: i64,
                   e: i64,
                   f: i64,
                   g: i64,
                   h: i64,
                   i: i64,
                   j: i64,
                   k: i64,
                   l: i64) -> i64 {
    var lo = a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6
    return lo + g * 7 + h * 8 + i * 9 + j * 10 + k * 11 + l * 12
}

ffi "c" fn whole(n: i32) -> i32 {
    var v: [i32]
    for i in 0..n {
        v.push(i)
    }

    var s = f"{v.size()} items"
    println(s)
    var t: i32 = 0
    for x in v {
        t += x
    }

    return t
}

ffi "c" fn pass(n: i64) -> i64 {
    return twelve<u8>(
        n,
        n + 1,
        n + 2,
        n + 3,
        n + 4,
        n + 5,
        n + 6,
        n + 7,
        n + 8,
        n + 9,
        n + 10,
        n + 11,
    )
}

// --- lit wiring -----------------------------------------------------------
// The library's own link words say lazy, so no default of the link hides a
// call that goes through a lazy entry.
// REQUIRES: run-x86_64-linux-gnu, sysroot-x86_64-linux-gnu, kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '%%s\n' '#include <stdio.h>' 'int whole(int); long pass(long);' 'int main(void) { setbuf(stdout, 0); printf("total %%d\n", whole(4)); printf("total %%d\n", whole(4)); printf("sum %%ld\n", pass(1)); printf("sum %%ld\n", pass(1)); return 0; }' > %t.d/main.c
// RUN: cd %t.d && %kairo %s --shared -O0 --target=x86_64-linux-gnu --ld-flags=-z --ld-flags=lazy -o lib0.so --cache-dir c0
// RUN: cd %t.d && %kcc --target=x86_64-linux-gnu main.c ./lib0.so -o m0 && ./m0 | %FileCheck %s
// RUN: cd %t.d && %kairo %s --shared -O2 --target=x86_64-linux-gnu --ld-flags=-z --ld-flags=lazy -o lib2.so --cache-dir c2
// RUN: cd %t.d && %kcc --target=x86_64-linux-gnu main.c ./lib2.so -o m2 && ./m2 | %FileCheck %s
// CHECK:      4 items
// CHECK-NEXT: total 6
// CHECK-NEXT: 4 items
// CHECK-NEXT: total 6
// CHECK-NEXT: sum 650
// CHECK-NEXT: sum 650
