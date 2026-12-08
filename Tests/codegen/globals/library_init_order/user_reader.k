// A user module whose global's initializer reads library state.
import os::probe

fn user_init() -> i32 {
    probe::init_count += 1
    return probe::init_count
}

pub var user_seen: i32 = user_init()
