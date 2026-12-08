// alpha.k's second import.
ffi "c" import "stdio.h"

fn note() -> i32 {
    printf("leaf\n")
    return 1
}

pub var seen: i32 = note()
