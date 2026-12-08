// Imported by type_check.k: every function of fs, tty and pipe that a UEFI target has.
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::pipe
import sys::tty

fn all() panic(FsError!, SpawnError!) {
    const p = OsStr::of("/a")
    var f = fs::open(p, fs::OpenOptions { read: true })
    fs::metadata(p, true)
    fs::handle_metadata(f.raw())
    fs::exists(p)
    fs::file_type(p, true)
    fs::size(p)
    fs::seek(f.raw(), 0, fs::Whence::End)
    fs::set_len(f.raw(), 0)
    fs::sync_all(f.raw())
    fs::sync_data(f.raw())
    fs::set_times(f.raw(), null, 0)
    fs::create_dir(p, 0o777)
    fs::remove_file(p)
    fs::remove_dir(p)
    fs::rename(p, p, true)
    fs::canonicalize(p)
    fs::current_dir()
    fs::set_current_dir(p)
    fs::copy(p, p)
    fs::copy_range(f.raw(), f.raw(), 1)
    for e in fs::DirReader::open(p) {
    }
    tty::is_terminal(handle::stdout())
    tty::size(handle::stdout())
    tty::enable_vt(handle::stdout())
    tty::write_text(handle::stdout(), b"x")
    tty::restore(handle::stdin(), tty::enter_raw(handle::stdin()))
    var q = pipe::create(true)
}

fn main() -> i32 {
    return 0
}
