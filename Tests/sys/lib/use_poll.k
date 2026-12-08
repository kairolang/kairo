// Calls every function of sys::poll that every target has, so a type check of this
// file checks each one's body for the target named on the command line.

import sys::error::*
import sys::handle
import sys::poll
import sys::poll::Completion

fn drive() panic(NetError!) -> usize {
    var n: usize = 0
    var p = poll::Poller::create()
    var src = poll::Source()
    var reading = poll::Op()
    var writing = poll::Op()
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    var got: [Completion] = []
    unsafe p.attach(&src, handle::stdin(), 7)
    unsafe p.submit_read(&src, &reading, &buf, null)
    unsafe p.submit_write(&src, &writing, b"sys", 0)
    unsafe p.cancel(&src, &reading)
    p.wake()
    while n < 2 {
        p.wait(&got, 1000000)
        for const done in got {
            match done {
                case .Finished(const key, const token, const bytes) { n += key + token + bytes }
                case .Failed(const key, const token, const error) { raise_io(error) }
                case .Cancelled(const key, const token) { n += 1 }
                case .ChildExited(const key) { n += 1 }
            }
        }
    }
    unsafe p.detach(&src)
    return n + poll::DEFAULT_BATCH
}

fn now() panic(FsError!) -> usize {
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    var n: usize = 0
    const r: usize? = poll::read_nonblocking(handle::stdin(), &buf)
    if r != null { n += r }
    const w: usize? = poll::write_nonblocking(handle::stdout(), b"sys")
    if w != null { n += w }
    return n
}

fn main() -> i32 {
    try {
        return (drive() + now()) as i32
    } catch {
        return 1
    }
}
