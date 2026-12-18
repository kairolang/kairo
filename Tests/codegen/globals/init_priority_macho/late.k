// main.k's second import: one global with a priority, one without.
ffi "c" import "stdio.h"

fn note(which: i32) -> i32 {
    printf("late %d\n", which)
    return which
}

pub var rest: i32 = note(1)

@init_priority(500)
pub var table: i32 = note(500)
