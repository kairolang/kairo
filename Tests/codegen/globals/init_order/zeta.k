// main.k's first import: its globals run before alpha's, the import written
// after it, whatever the names sort as.
ffi "c" import "stdio.h"

import self::base

fn note() -> i32 {
    printf("zeta base=%d\n", base::seen)
    return 1
}

pub var seen: i32 = note()
