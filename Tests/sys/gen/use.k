// Calls every generated function of the fixture tree, so a type check of this file checks
// each one's body for the target named on the command line.

import self::golden::env
import self::golden::fs
import self::golden::handle
import self::golden::info
import self::golden::once
import self::golden::os_str::*
import self::golden::rand
import self::golden::scan
import self::golden::tty

fn main() -> i32 {
    once::init()
    var bytes: [u8; 16]
    var buf: [u8;] = bytes[0..16]
    const h = handle::RawHandle { value: 0 }
    const n: usize = try handle::read(h, &buf) catch => 0
    try {
        handle::close(handle::Handle::adopt(h))
    } catch {
    }
    const name = OsStr { bytes: b"HOME" }
    const home? = env::get(name)
    const size: u32 = try fs::metadata(name).size catch => 0
    rand::fill(&buf)
    if tty::is_terminal(h) && home != null && scan::find_byte(buf, 0) != null {
        return (n + size as usize + info::page_size()) as i32
    }
    return 0
}
