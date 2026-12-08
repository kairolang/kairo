// main.k's second import. `table` has a priority, `rest` has none, so
// `rest` keeps its place in source order and `table` runs ahead of every
// global without one.
ffi "c" import "stdio.h"

fn note(which: i32) -> i32 {
    printf("late %d\n", which)
    return which
}

pub var rest: i32 = note(1)

@init_priority(500)
pub var table: i32 = note(500)
