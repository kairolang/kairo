// sys::fs::seek on the FAT driver at the edges of its arithmetic: an offset
// whose sum with the position or the size passes i64 (or 4 GiB, or zero) is
// InvalidInput and leaves the position alone.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn refused(h: handle::RawHandle, offset: i64, whence: fs::Whence) -> bool {
    try {
        fs::seek(h, offset, whence)
        return false
    } catch e: IoError {
        return e.kind == ErrorKind::InvalidInput
    } catch {
        return false
    }
}

fn main() -> i32 {
    say(b"seek range:\n")
    try {
        var f = fs::open(OsStr::of("/s.bin"), fs::OpenOptions { write: true, create: true })
        handle::write(f.raw(), OsStr::of("0123456789").bytes())
        const max: i64 = 0x7FFFFFFFFFFFFFFF
        var good = refused(f.raw(), max, fs::Whence::Current)
        good = good && refused(f.raw(), max, fs::Whence::End)
        good = good && refused(f.raw(), max, fs::Whence::Start)
        good = good && refused(f.raw(), -11, fs::Whence::Current)
        good = good && refused(f.raw(), 0x100000000, fs::Whence::Start)
        say(if good => b"refused ok\n" else => b"refused FAILED\n")
        say(if fs::seek(f.raw(), 0, fs::Whence::Current) == 10 => b"position kept ok\n" else => b"position moved\n")
        say(if fs::seek(f.raw(), 4, fs::Whence::Start) == 4 && fs::seek(f.raw(), -1, fs::Whence::End) == 9 => b"seek ok\n" else => b"seek wrong\n")
        handle::close(f)
    } catch {
        say(b"failed\n")
    }

    say(b"seek range done\n")
    return 0
}
