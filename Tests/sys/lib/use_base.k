// Calls every function of the sys modules that exist on every target with an OS,
// WASI included, so a type check of this file checks each one's body for the target
// named on the command line.

import sys::args
import sys::env
import sys::error::*
import sys::handle
import sys::info
import sys::mem
import sys::os_str::*
import sys::rand
import sys::time

pub fn base() -> usize {
    var bytes: [u8; 16]
    var buf: [u8;] = bytes[0..16]
    var total: usize = 0
    try {
        total += handle::read(handle::stdin(), &buf)
        total += handle::write(handle::stdout(), buf[0..4])
        total += handle::write(handle::stderr(), buf[0..4])
        total += handle::read_at(handle::stdin(), &buf, 0)
        total += handle::write_at(handle::stdout(), buf[0..4], 0)
        var parts: [[u8;]; 1] = [buf]
        var views: [[const u8;]; 1] = [buf[0..4]]
        var into: [[u8;];] = parts[0..1]
        var from: [[const u8;];] = views[0..1]
        total += handle::read_v(handle::stdin(), into)
        total += handle::write_v(handle::stdout(), from)
        handle::set_inheritable(handle::stdout(), false)
        handle::close(unsafe handle::Handle::adopt(handle::stdin()))
        rand::try_fill(&buf)
        const size = mem::page_size() + mem::granularity()
        const a = mem::map(size)
        const b = mem::reserve(size)
        unsafe {
            mem::commit(b, size, mem::Access::ReadWrite)
            mem::protect(b, size, mem::Access::Read)
            mem::discard(a, size)
            mem::decommit(b, size)
            mem::release(a, size)
            mem::release(b, size)
        }
        total += info::hostname().size()
    } catch {
        total = 0
    }
    rand::fill(&buf)
    time::sleep_ns(1)
    time::sleep_until(time::monotonic_ns())
    total += ((time::wall_ns() ?? 0) as u64 + time::monotonic_ns()) as usize
    total += info::cpu_count() + info::os_version().major as usize
    const home: OsString? = env::get(OsStr::of("HOME"))
    if home != null { total += home.size() }
    const first: OsStr? = args::get(0)
    if first != null { total += first.size() + args::count() }
    const text: string? = to_string(OsStr::from_bytes(b"abc"))
    if text != null { total += 1 }
    return total
}

fn main() -> i32 {
    return base() as i32
}
