// Poller::watch_exit on a tier that cannot start another program.

import sys::error::*
import sys::handle
import sys::poll

fn watch() unsafe panic(SpawnError!) {
    var p = poll::Poller::create()
    var src = poll::Source()
    p.watch_exit(&src, handle::RawHandle { value: 3 }, 9)
}

fn main() -> i32 {
    return 0
}
