// A file written now is as old as the wall clock says, on a FAT volume with
// no operating system (no RUN line: file_date_run.k and uefi/file_date_run.k
// build it). FAT keeps the machine clock's local time and no zone

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::standin::clock
import sys::time

ffi "c" fn os_rt_say(msg: unsafe *const u8, len: usize)

eval SECOND: i64 = 1000000000
eval HOUR:   i64 = 3600

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    unsafe os_rt_say(line.data() as unsafe *const u8, line.size())
}

fn modified(const path: string) panic(FsError!) -> i64 {
    return fs::metadata(OsStr::of(path), true).modified / SECOND
}

fn put(const path: string) panic(FsError!) {
    var f = fs::open(
        OsStr::of(path),
        fs::OpenOptions { write: true, create: true },
    )

    handle::write(f.raw(), b"now")
    handle::close(f)
}

// writes `path` and says how far its time is from the wall clock's:
// FAT counts in steps of two seconds, and a loaded host may take some more
fn put_now(const path: string) panic(FsError!) {
    put(path)
    const ago = (time::wall_ns() ?? 0) / SECOND - modified(path)
    say(
        f"{path}: {if ago >= -2 && ago < 60 => string("the wall clock's time") else => f"{ago} s before it"}",
    )
}

fn steps() panic(FsError!) {
    if clock::wall_clock_ns() == null {
        put("/none.txt")
        say(f"no date: written at {modified("/none.txt")}")
        return
    }

    put_now("/utc.txt")
    clock::set_wall_zone(-300)
    put_now("/west.txt")

    // the bytes on the disk are local time: read as UTC they are 5 h early
    const west = modified("/west.txt")
    clock::set_wall_zone(0)
    say(f"read as UTC: {(modified("/west.txt") - west) / HOUR} h")

    // a time that is set comes back in the zone it was set in
    clock::set_wall_zone(330)
    var f = fs::open(OsStr::of("/west.txt"), fs::OpenOptions { write: true })
    fs::set_times(f.raw(), null, 1804136766 * SECOND)
    handle::close(f)
    say(f"set at 330: {modified("/west.txt")}")
    clock::set_wall_zone(0)
    say(f"read as UTC: {modified("/west.txt") - 1804136766} s")
}

fn main() -> i32 {
    try {
        steps()
    } catch {
        say("error")
    }

    say("file date done")
    return 0
}
