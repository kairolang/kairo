// A library global with no priority: the libraries' default.
import os::count

fn reader_init() -> i32 {
    count::ran += 1
    return count::ran
}

pub var reader_seen: i32 = reader_init()
