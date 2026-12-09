// What no UEFI program may call: a Unix socket's name.

import sys::error::*
import sys::net
import sys::net::OsAddr

fn main() -> i32 {
    try {
        const a = OsAddr::unix(b"/tmp/x")
        const b = OsAddr::unix_abstract(b"x")
    } catch {
        return 1
    }

    return 0
}
