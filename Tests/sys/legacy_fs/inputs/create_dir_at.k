// fs::create_dir_at on a FAT volume, which has no links. Booted by
// create_dir_at_run.k on a legacy BIOS machine and by ../uefi/create_dir_at_run.k.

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

fn ok(step: [const u8;], good: bool) {
    say(step)
    say(if good => b" ok\n" else => b" FAILED\n")
}

// whether making `name` under `dir` raises AlreadyExists
fn taken(dir: handle::RawHandle, name: [const u8;]) panic(FsError!) -> bool {
    try {
        fs::create_dir_at(dir, OsStr::from_bytes(name), 0o755)
    } catch e: AlreadyExists {
        return true
    }

    return false
}

// the kind of the IoError making `name` under `dir` raises, null when it is made
fn refusal(dir: handle::RawHandle, name: [const u8;]) panic(FsError!) -> ErrorKind? {
    try {
        fs::create_dir_at(dir, OsStr::from_bytes(name), 0o755)
    } catch e: IoError {
        return e.kind
    }

    return null
}

fn is_dir(name: [const u8;]) panic(FsError!) -> bool {
    return fs::file_type(OsStr::from_bytes(name), true) == fs::FileType::Dir
}

fn open_dir(name: [const u8;]) panic(FsError!) -> handle::Handle {
    return fs::open(
        OsStr::from_bytes(name),
        fs::OpenOptions { directory: true },
    )
}

// whether another `_at` call under `f` raises NotADirectory
fn no_directory(f: handle::RawHandle, call: i32) panic(FsError!) -> bool {
    const name = OsStr::of("under")
    try {
        if call == 0 {
            var h = fs::open_at(f, name, fs::OpenOptions { })
        } else if call == 1 {
            fs::metadata_at(f, name, true)
        } else if call == 2 {
            fs::remove_at(f, name, false)
        } else {
            fs::rename_at(f, name, fs::cwd(), name, false)
        }
    } catch e: IoError {
        return e.kind == ErrorKind::NotADirectory
    }

    return false
}

// an empty name is no entry, and not the directory itself
fn empty_is_missing(d: handle::Handle) panic(FsError!) -> bool {
    var missing = 0
    try {
        fs::remove_at(d.raw(), OsStr::of(""), true)
    } catch e: NotFound {
        ++missing
    }

    try {
        fs::metadata_at(d.raw(), OsStr::of(""), true)
    } catch e: NotFound {
        ++missing
    }

    try {
        var h = fs::open_at(d.raw(), OsStr::of(""), fs::OpenOptions { })
    } catch e: NotFound {
        ++missing
    }

    return missing == 3 && is_dir(b"/kept")
}

fn steps() panic(FsError!) {
    fs::create_dir(OsStr::of("/dir"), 0o755)
    {
        var h = fs::open(
            OsStr::of("/dir/file"),
            fs::OpenOptions { write: true, create: true },
        )
    }

    var d = open_dir(b"/dir")
    fs::create_dir_at(d.raw(), OsStr::of("sub"), 0o755)
    ok(b"under", is_dir(b"/dir/sub"))

    ok(
        b"taken",
        taken(d.raw(), b"sub")
            && taken(d.raw(), b"file")
            && taken(d.raw(), b"sub/")
            && taken(d.raw(), b".")
            && taken(fs::cwd(), b"/dir/"),
    )

    fs::create_dir_at(d.raw(), OsStr::of("closed/"), 0o755)
    fs::create_dir_at(d.raw(), OsStr::of("sub/../dotted"), 0o755)
    fs::create_dir_at(d.raw(), OsStr::of("/absolute"), 0o755)
    ok(
        b"paths",
        is_dir(b"/dir/closed") && is_dir(b"/dir/dotted") && is_dir(b"/absolute"),
    )

    var f     = fs::open(OsStr::of("/dir/file"), fs::OpenOptions { })
    var kind? = refusal(f.raw(), b"under")
    ok(b"no directory", kind == ErrorKind::NotADirectory)
    ok(b"open_at", no_directory(f.raw(), 0))
    ok(b"metadata_at", no_directory(f.raw(), 1))
    ok(b"remove_at", no_directory(f.raw(), 2))
    ok(b"rename_at", no_directory(f.raw(), 3))

    fs::create_dir(OsStr::of("/kept"), 0o755)
    ok(b"empty name", empty_is_missing(open_dir(b"/kept")))
}

fn main() -> i32 {
    try {
        steps()
    } catch {
        say(b"error\n")
        return 1
    }

    say(b"create dir at done\n")
    return 0
}
