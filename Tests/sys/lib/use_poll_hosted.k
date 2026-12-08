// Calls what sys::poll has only where a program can start another: the watch on a
// child's end.

import sys::error::*
import sys::handle::RawHandle
import sys::poll
import sys::poll::Completion

fn main() -> i32 {
    try {
        var p = poll::Poller::create()
        var child = poll::Source()
        var got: [Completion] = []
        unsafe p.watch_exit(&child, RawHandle { value: 3 }, 9)
        p.wait(&got, 0)
        unsafe p.detach(&child)
        return got.size() as i32
    } catch {
        return 1
    }
}
