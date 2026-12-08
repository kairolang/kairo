// Imported by zeta.k and alpha.k: the diamond's bottom, initialized once,
// before either.
ffi "c" import "stdio.h"

fn note() -> i32 {
    printf("base\n")
    return 1
}

pub var seen: i32 = note()
