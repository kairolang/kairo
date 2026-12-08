// Calls every function of the sys modules a hosted target has beyond use_base.k's, so
// a type check of this file checks each one's body for the target named on the command
// line.

import sys::dl
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::pipe
import sys::signal
import sys::tty

fn files() panic(FsError!) -> u64 {
    const p = OsStr::of("sys_use.txt")
    const q = OsStr::of("sys_use_2.txt")
    var n: u64 = 0
    var opts = fs::OpenOptions { write: true, create: true }
    var h = fs::open(p, opts)
    var again = fs::open_at(fs::cwd(), p, fs::OpenOptions { read: true })
    fs::sync_all(h.raw())
    fs::sync_data(h.raw())
    fs::set_len(h.raw(), 3)
    n += fs::seek(h.raw(), 0, fs::Whence::End)
    n += fs::handle_metadata(h.raw()).size
    handle::close(h)
    const m = fs::metadata(p, true)
    n += m.size + fs::metadata_at(fs::cwd(), p, false).size + fs::size(p)
    if fs::file_type(p, true) != fs::FileType::File || !fs::exists(p) { n = 0 }
    fs::rename(p, q, true)
    fs::rename_at(fs::cwd(), q, fs::cwd(), p, false)
    fs::hard_link(p, q)
    fs::remove_file(q)
    fs::symlink(p, q, false)
    n += fs::read_link(q).size() as u64
    n += fs::canonicalize(p).size() as u64 + fs::current_dir().size() as u64
    fs::set_mode(p, 0o644)
    fs::create_dir(OsStr::of("sys_use_dir"), 0o755)
    fs::set_current_dir(OsStr::of("."))
    var r = fs::DirReader::open(OsStr::of("."))
    for e in r {
        if e.file_type == null { n += e.name.size() as u64 }
    }
    fs::remove_dir(OsStr::of("sys_use_dir"))
    fs::remove_at(fs::cwd(), q, false)
    fs::remove_file(p)
    return n
}

fn rest() panic(FsError!) -> usize {
    var n: usize = 0
    const out = handle::stdout()
    if tty::is_terminal(out) { n += 1 }
    const size: tty::Size? = tty::size(out)
    if size != null { n += size.cols as usize }
    tty::enable_vt(out)
    n += tty::write_text(out, b"sys")
    var lib = dl::Library::open(OsStr::of("libsys_use.so"))
    if lib.symbol(OsStr::of("sys_use")) != null { n += 1 }
    dl::close(lib)
    var me = dl::Library::this_program()
    if me.symbol(OsStr::of("main")) != null { n += 1 }
    return n
}

fn signals() panic(SpawnError!) -> usize {
    var p = pipe::create(false)
    var n: usize = 0
    if p.read.raw().value != p.write.raw().value { n += 1 }
    signal::ignore(signal::Signal::Interrupt)
    signal::reset(signal::Signal::Interrupt)
    signal::raise(signal::Signal::Interrupt)
    if signal::number(signal::Signal::Alarm) == null { n += 1 }
    return n
}

fn main() -> i32 {
    var total: usize = 0
    try {
        total += files() as usize + rest()
    } catch {
        total = 1
    }
    try {
        total += signals()
    } catch {
        total = 2
    }
    return total as i32
}
