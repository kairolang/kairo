// remove_at, rename_at and metadata_at under a directory handle on Windows: the call takes
// the handle itself, so a directory moved away while the call runs, with a
// link put in its place, does not lead it elsewhere. A second thread trades
// the names without stop while the calls are made, and what reaches the
// directory the link names is counted. The kinds of the errors are those of
// the calls that take a path.

import std::io
import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::handle::RawHandle
import sys::os_str::*
import sys::osthread

eval ROUNDS: u32 = 300

// what a call answered: done, an error's type, or an IoError's kind from 10 up
eval DONE:      u32 = 0
eval NOT_FOUND: u32 = 1
eval EXISTS:    u32 = 2
eval DENIED:    u32 = 3
eval NOT_DIR:   u32 = 10 + ErrorKind::NotADirectory as u8 as u32
eval NOT_EMPTY: u32 = 10 + ErrorKind::DirectoryNotEmpty as u8 as u32
eval BAD_NAME:  u32 = 10 + ErrorKind::InvalidFilename as u8 as u32
eval BAD_INPUT: u32 = 10 + ErrorKind::InvalidInput as u8 as u32

var stop:   u32 = 0
var swaps:  u32 = 0
var failed: u32 = 0

fn s(t: [const u8;]) -> OsStr {
    return OsStr::from_bytes(t)
}

fn want(what: string, got: u32, expected: u32) {
    if got != expected {
        io::println(f"{what}: {got}, not {expected}")
        ++failed
    }
}

fn there(name: [const u8;]) -> u32 {
    return fs::exists(s(name)) as u32
}

fn put(name: [const u8;], text: [const u8;]) panic(FsError!) {
    var h = fs::open(
        s(name),
        fs::OpenOptions { write: true, create: true, truncate: true },
    )

    handle::write(h.raw(), text)
}

// a file made through the handle, which the swapping cannot mislead
fn put_under(d: RawHandle, name: [const u8;]) panic(FsError!) {
    var h = fs::open_at(
        d,
        s(name),
        fs::OpenOptions { write: true, create: true, truncate: true },
    )

    handle::write(h.raw(), b"h")
}

fn held(name: [const u8;]) panic(FsError!) -> handle::Handle {
    return fs::open(s(name), fs::OpenOptions { directory: true })
}

fn renamed(from: [const u8;], to: [const u8;]) -> bool {
    try {
        fs::rename(s(from), s(to), true)
        return true
    } catch {
        return false
    }
}

// "held" is the directory and "link" a link to "victim": they trade names
fn swapper(arg: unsafe *void) {
    while __builtin_atomic_load(const &stop, MemoryOrder::Acquire) == 0 {
        if renamed(b"held", b"real") && renamed(b"link", b"held") {
            __builtin_atomic_fetch_add(&swaps, 1, MemoryOrder::AcqRel)
        }

        renamed(b"held", b"link")
        renamed(b"real", b"held")
    }
}

// --- remove_at -------------------------------------------------------------

fn removed(d: RawHandle, name: [const u8;], is_dir: bool) -> u32 {
    try {
        fs::remove_at(d, s(name), is_dir)
    } catch e: NotFound {
        return NOT_FOUND
    } catch e: PermissionDenied {
        return DENIED
    } catch e: IoError {
        return 10 + e.kind as u8 as u32
    } catch {
        return 9
    }

    return DONE
}

fn check_remove() panic(FsError!) {
    fs::create_dir(s(b"rm"), 0o755)
    put(b"rm/file", b"f")
    put(b"rm/kept", b"k")
    put(b"rm/ro", b"r")
    fs::set_mode(s(b"rm/ro"), 0o444)
    put(b"rm/shared", b"s")
    fs::create_dir(s(b"rm/empty"), 0o755)
    fs::create_dir(s(b"rm/full"), 0o755)
    put(b"rm/full/inner", b"i")
    fs::symlink(s(b"kept"), s(b"rm/flink"), false)
    fs::symlink(s(b"full"), s(b"rm/dlink"), true)
    var   h = held(b"rm")
    const d = h.raw()
    want("missing", removed(d, b"missing", false), NOT_FOUND)
    want("missing/child", removed(d, b"missing/child", false), NOT_FOUND)
    want("no name", removed(d, b"", false), NOT_FOUND)
    want("a file as a directory", removed(d, b"file", true), NOT_DIR)
    want("a directory as a file", removed(d, b"full", false), DENIED)
    want("a full directory", removed(d, b"full", true), NOT_EMPTY)
    want("file/", removed(d, b"file/", false), BAD_NAME)
    want("empty/ as a file", removed(d, b"empty/", false), DENIED)
    want("file", removed(d, b"file", false), DONE)
    want("read-only file", removed(d, b"ro", false), DONE)
    want("empty/", removed(d, b"empty/", true), DONE)
    want("full//inner", removed(d, b"full//inner", false), DONE)
    want("file link as a directory", removed(d, b"flink", true), NOT_DIR)
    want("file link", removed(d, b"flink", false), DONE)
    want("directory link as a file", removed(d, b"dlink", false), DENIED)
    want("directory link", removed(d, b"dlink", true), DONE)
    want("file left", there(b"rm/file"), 0)
    want("read-only file left", there(b"rm/ro"), 0)
    want("empty left", there(b"rm/empty"), 0)
    want("links left", there(b"rm/flink") + there(b"rm/dlink"), 0)
    want("targets left", there(b"rm/kept") + there(b"rm/full"), 2)

    // the name goes at once although the file is open
    {
        var open = fs::open(s(b"rm/shared"), fs::OpenOptions { })
        want("open file", removed(d, b"shared", false), DONE)
        want("open file's name left", there(b"rm/shared"), 0)
    }

    var f = fs::open(s(b"rm/kept"), fs::OpenOptions { })
    want("under a file", removed(f.raw(), b"x", false), NOT_DIR)
    want("no name under a file", removed(f.raw(), b"", false), NOT_DIR)
}

// files and directories of the held one removed: what went from "victim"
fn swap_remove(d: RawHandle) panic(FsError!) -> u32 {
    var out: u32 = 0
    for var i: u32 = 0; i < ROUNDS; ++i {
        const dir               = (i & 1) != 0
        var   name: [const u8;] = b"x"
        var   far:  [const u8;] = b"victim/x"
        if dir {
            name = b"sub"
            far  = b"victim/sub"
            try {
                fs::create_dir_at(d, s(name), 0o755)
            } catch e: AlreadyExists { }
        } else {
            put_under(d, name)
        }

        removed(d, name, dir)
        if !fs::exists(s(far)) {
            ++out
            if dir {
                fs::create_dir(s(far), 0o755)
            } else {
                put(far, b"victim!")
            }
        }
    }

    return out
}

// --- rename_at -------------------------------------------------------------

fn moved(d: RawHandle, from: [const u8;], e: RawHandle, to: [const u8;], no_replace: bool) -> u32 {
    try {
        fs::rename_at(d, s(from), e, s(to), no_replace)
    } catch x: NotFound {
        return NOT_FOUND
    } catch x: AlreadyExists {
        return EXISTS
    } catch x: PermissionDenied {
        return DENIED
    } catch x: IoError {
        return 10 + x.kind as u8 as u32
    } catch {
        return 9
    }

    return DONE
}

fn size_of(name: [const u8;]) -> u32 {
    try {
        return fs::size(s(name)) as u32
    } catch {
        return 999
    }
}

fn check_rename() panic(FsError!) {
    fs::create_dir(s(b"mv"), 0o755)
    fs::create_dir(s(b"mv/dir"), 0o755)
    fs::create_dir(s(b"mv/sub"), 0o755)
    put(b"mv/one", b"1")
    put(b"mv/two", b"22")
    put(b"mv/ro", b"r")
    fs::set_mode(s(b"mv/ro"), 0o444)
    fs::symlink(s(b"two"), s(b"mv/link"), false)
    var   h = held(b"mv")
    var   g = held(b"mv/sub")
    const d = h.raw()
    want("missing", moved(d, b"missing", d, b"x", false), NOT_FOUND)
    want(
        "into a missing directory",
        moved(d, b"one", d, b"missing/x", false),
        NOT_FOUND,
    )

    want("no old name", moved(d, b"", d, b"x", false), NOT_FOUND)
    want("no new name", moved(d, b"one", d, b"", false), NOT_FOUND)
    want("kept from", moved(d, b"one", d, b"two", true), EXISTS)
    want("over a directory", moved(d, b"one", d, b"dir", false), DENIED)
    want("over a read-only file", moved(d, b"one", d, b"ro", false), DENIED)
    want("file/", moved(d, b"one/", d, b"x", false), BAD_NAME)
    want("to file/", moved(d, b"one", d, b"x/", false), NOT_DIR)
    want(
        "a directory into itself",
        moved(d, b"sub", d, b"sub/in", false),
        BAD_INPUT,
    )

    want("replacing", moved(d, b"one", d, b"two", false), DONE)
    want("replaced", size_of(b"mv/two"), 1)
    want("directory/", moved(d, b"dir/", d, b"moved/", false), DONE)
    want("moved directory", there(b"mv/moved") + there(b"mv/dir"), 1)
    want("a link", moved(d, b"link", d, b"link2", false), DONE)
    want(
        "the link moved",
        (fs::file_type(s(b"mv/link2"), false) == fs::FileType::Symlink) as u32,
        1,
    )

    want("to a name of two parts", moved(d, b"two", d, b"sub/two", false), DONE)
    want(
        "from a name of two parts",
        moved(d, b"sub/two", d, b"two", false),
        DONE,
    )

    want("back in place", size_of(b"mv/two"), 1)
    want("between handles", moved(d, b"two", g.raw(), b"two", false), DONE)
    want(
        "to a path",
        moved(g.raw(), b"two", fs::cwd(), b"mv/back", false),
        DONE,
    )

    want(
        "from a path, kept from",
        moved(fs::cwd(), b"mv/back", d, b"ro", true),
        EXISTS,
    )

    want(
        "from a path",
        moved(fs::cwd(), b"mv/back", g.raw(), b"three", false),
        DONE,
    )

    want(
        "from dot-dot",
        moved(g.raw(), b"../sub/three", g.raw(), b"four", false),
        DONE,
    )

    want(
        "to dot-dot",
        moved(g.raw(), b"four", g.raw(), b"../five", false),
        DONE,
    )

    want("where it ended", size_of(b"mv/five"), 1)
    var f = fs::open(s(b"mv/five"), fs::OpenOptions { })
    want("from under a file", moved(f.raw(), b"x", d, b"y", false), NOT_DIR)
    want("to under a file", moved(d, b"missing", f.raw(), b"y", false), NOT_DIR)
}

// renames under the held directory, from it and into it: what moved in
// "victim"
fn swap_rename(d: RawHandle) panic(FsError!) -> u32 {
    var out: u32 = 0
    for var i: u32 = 0; i < ROUNDS; ++i {
        match i % 3 {
            case 0 {
                put_under(d, b"a")
                moved(d, b"a", d, b"b", false)
            } case 1 {
                put(b"src/a", b"h")
                moved(fs::cwd(), b"src/a", d, b"b", false)
            } default {
                put_under(d, b"a")
                moved(d, b"a", fs::cwd(), b"out/a", false)
            }
        }

        if fs::exists(s(b"victim/b")) {
            ++out
            fs::remove_file(s(b"victim/b"))
        }

        if !fs::exists(s(b"victim/a")) {
            ++out
            put(b"victim/a", b"victim!")
        }
    }

    return out
}

// --- metadata_at -----------------------------------------------------------

fn kind_of(d: RawHandle, name: [const u8;], follow: bool) -> u32 {
    try {
        const m = fs::metadata_at(d, s(name), follow)
        match m.file_type {
            case fs::FileType::File {
                return 100
            } case fs::FileType::Dir {
                return 101
            } case fs::FileType::Symlink {
                return 102
            } default {
                return 103
            }
        }
    } catch e: NotFound {
        return NOT_FOUND
    } catch e: IoError {
        return 10 + e.kind as u8 as u32
    } catch {
        return 9
    }
}

fn check_metadata() panic(FsError!) {
    fs::create_dir(s(b"md"), 0o755)
    fs::create_dir(s(b"md/dir"), 0o755)
    put(b"md/file", b"data")
    // Wine resolves a relative target from where the link was made
    fs::set_current_dir(s(b"md"))
    fs::symlink(s(b"file"), s(b"flink"), false)
    fs::symlink(s(b"dir"), s(b"dlink"), true)
    fs::symlink(s(b"gone"), s(b"dangle"), false)
    fs::symlink(s(b"loop"), s(b"loop"), false)
    fs::set_current_dir(s(b".."))
    var   h = held(b"md")
    const d = h.raw()
    want("a file", kind_of(d, b"file", false), 100)
    want("a directory", kind_of(d, b"dir", false), 101)
    want("a link", kind_of(d, b"flink", false), 102)
    want("a link followed", kind_of(d, b"flink", true), 100)
    want("a directory link followed", kind_of(d, b"dlink", true), 101)
    want("a dangling link", kind_of(d, b"dangle", false), 102)
    want("a dangling link followed", kind_of(d, b"dangle", true), NOT_FOUND)
    want(
        "a loop followed",
        kind_of(d, b"loop", true),
        10 + ErrorKind::FilesystemLoop as u8 as u32,
    )

    want("directory/", kind_of(d, b"dir/", false), 101)
    want("file/", kind_of(d, b"file/", true), BAD_NAME)
    want("missing", kind_of(d, b"missing", true), NOT_FOUND)
    want("missing/child", kind_of(d, b"missing/child", true), NOT_FOUND)
    want("no name", kind_of(d, b"", true), NOT_FOUND)
    var f = fs::open(s(b"md/file"), fs::OpenOptions { })
    want("under a file", kind_of(f.raw(), b"x", true), NOT_DIR)
    want("no name under a file", kind_of(f.raw(), b"", true), NOT_DIR)
}

// what is read under the held directory: answers that are "victim"'s
fn swap_metadata(d: RawHandle) panic(FsError!) -> u32 {
    var out: u32 = 0
    put_under(d, b"y")
    put(b"victim/y", b"victim!")
    for var i: u32 = 0; i < ROUNDS; ++i {
        try {
            if fs::metadata_at(d, s(b"y"), true).size != 1 {
                ++out
            }
        } catch { }
    }

    return out
}

// ---------------------------------------------------------------------------

fn escapes(what: string, out: u32) {
    io::println(
        f"{what}: {out} of {ROUNDS} left the held directory, {swaps} swaps",
    )

    if out != 0 {
        ++failed
    }
}

fn check() panic(FsError!) {
    fs::create_dir(s(b"held"), 0o755)
    fs::create_dir(s(b"victim"), 0o755)
    try {
        fs::symlink(s(b"victim"), s(b"link"), true)
    } catch e: PermissionDenied {
        // Windows without developer mode or the privilege makes no link
        return
    }

    check_remove()
    check_rename()
    check_metadata()
    fs::create_dir(s(b"src"), 0o755)
    fs::create_dir(s(b"out"), 0o755)
    put(b"victim/a", b"victim!")

    fs::create_dir(s(b"victim/sub"), 0o755)
    put(b"victim/x", b"victim!")
    var d  = held(b"held")
    var th = try unsafe osthread::create(swapper, &null, osthread::Options { }) catch => crash!()
    escapes("remove", swap_remove(d.raw()))
    escapes("rename", swap_rename(d.raw()))
    escapes("metadata", swap_metadata(d.raw()))

    __builtin_atomic_store(&stop, 1, MemoryOrder::Release)
    osthread::join(std::move(th))
    // the swapping has to have run beside the calls
    if swaps < ROUNDS / 10 {
        io::println(f"only {swaps} swaps")
        ++failed
    }
}

fn main() -> i32 {
    const named? = env::get(OsStr::of("SYS_TEST_DIR"))
    if named == null {
        return 100
    }

    try {
        fs::set_current_dir(named.as_os_str())
        check()
    } catch {
        return 101
    }

    return failed as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %s -o %t/atdir.exe --cache-dir %t/c
// RUN: env SYS_TEST_DIR=%t/d %wine %t/atdir.exe
