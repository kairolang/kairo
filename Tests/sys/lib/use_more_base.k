// Calls the sys functions every tier has that use_base.k does not: the
// environment lock behind env::get, and sync's wait and wakes.

import sys::env
import sys::os_str::*
import sys::sync

fn more_base() -> i32 {
    var word: u32 = 0
    if !sync::wait(const &word, 1, 10) { return 1 }
    sync::wake_one(const &word)
    sync::wake_all(const &word)
    if env::get(OsStr::of("SYS_USE")) == null { return 2 }
    return 0
}
