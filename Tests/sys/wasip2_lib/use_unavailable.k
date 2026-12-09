// The functions of sys::net that wasi:sockets cannot give: each call is a
// compile error with the reason on wasm32-wasip2.

import sys::error::*
import sys::net
import sys::net::OsAddr

fn drive() panic(NetError!) -> i32 {
    var s = net::open(net::Family::V4, net::Kind::Stream)
    net::set_nodelay(s.raw(), true)
    if net::nodelay(s.raw()) { return 1 }
    net::set_linger(s.raw(), 1)
    const u = OsAddr::unix(b"/tmp/x")
    return 0
}

fn main() -> i32 {
    try {
        return drive()
    } catch {
        return 1
    }
}
