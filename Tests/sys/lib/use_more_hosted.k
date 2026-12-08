// Calls the sys functions of hosted modules that use_hosted.k does not:
// file times, locks and copies, a terminal's raw mode, env::set.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn more_files() panic(FsError!) -> usize {
    var h = fs::open(OsStr::of("sys_use_more.txt"), fs::OpenOptions { write: true, create: true })
    var g = fs::open_at(fs::cwd(), OsStr::of("sys_use_more_2.txt"), fs::OpenOptions { write: true, create: true })
    fs::set_times(h.raw(), null, 5)
    fs::lock(h.raw(), fs::LockKind::Shared)
    var n: usize = 0
    if fs::try_lock(h.raw(), fs::LockKind::Exclusive) { n += 1 }
    fs::unlock(h.raw())
    n += fs::copy_range(h.raw(), g.raw(), 10)
    var m = tty::enter_raw(handle::stdin())
    tty::restore(handle::stdin(), m)
    return n
}

fn more_env() panic(SpawnError!) {
    unsafe env::set(OsStr::of("SYS_USE"), OsStr::of("1"))
    unsafe env::set(OsStr::of("SYS_USE"), null)
}
