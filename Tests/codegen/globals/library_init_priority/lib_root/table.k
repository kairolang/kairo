// The init table: a library global at a priority below the libraries'
// default, so it runs before every other library global.
import os::count

fn table_init() -> i32 {
    count::ran += 1
    return count::ran
}

@init_priority(300)
pub var table_seen: i32 = table_init()
