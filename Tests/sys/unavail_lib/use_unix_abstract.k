// OsAddr::unix_abstract off Linux.

import sys::error::*
import sys::net::OsAddr

fn abstract_name() panic(NetError!) -> OsAddr {
    return OsAddr::unix_abstract(b"sys")
}

fn main() -> i32 {
    return 0
}
