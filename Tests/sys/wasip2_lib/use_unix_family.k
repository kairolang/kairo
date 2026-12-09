// A Unix socket on WASI preview 2, which wasi:sockets does not have: the
// Unix family does not exist there, so naming it fails the build.

import sys::error::*
import sys::net

fn main() -> i32 {
    try {
        var s = net::open(net::Family::Unix, net::Kind::Stream)
    } catch {
        return 1
    }

    return 0
}
