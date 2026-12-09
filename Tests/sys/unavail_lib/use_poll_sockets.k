// The Poller's four socket submissions on a tier with no sockets.

import sys::error::*
import sys::poll

fn submit(@inout p: poll::Poller, @inout src: poll::Source, @inout rec: poll::Op, @inout buf: [u8;]) unsafe panic(NetError!) {
    p.submit_accept(&src, &rec, &buf)
    p.submit_connect(&src, &rec, b"x")
    p.submit_recv(&src, &rec, &buf)
    p.submit_send(&src, &rec, b"x")
}

fn main() -> i32 {
    return 0
}
