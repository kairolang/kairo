// sys::fs and sys::tty on WASI, over wasi-libc: a program creates, writes,
// reads, lists, renames, links and removes files in a preopened directory,
// and asks whether its descriptors are terminals. A wasm32-wasi module only
// runs under a WASI runtime, so the run is skipped where wasmtime is not
// installed; the compile and the link are not.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn put(name: OsStr, text: [const u8;]) panic(FsError!) {
    var h = fs::open(name, fs::OpenOptions { write: true, create: true, truncate: true })
    var done: usize = 0
    while done < text.size() {
        done += handle::write(h.raw(), text[done..text.size()])
    }
}

fn get(name: OsStr, @inout buf: [u8;]) panic(FsError!) -> usize {
    var h = fs::open(name, fs::OpenOptions { read: true })
    return handle::read(h.raw(), &buf)
}

fn check() panic(FsError!) -> i32 {
    const a = OsStr::of("a.txt")
    const b = OsStr::of("b.txt")

    put(a, OsStr::of("hello wasi").bytes())
    var buf = [u8]::with_size(32)
    var view: [u8;] = buf
    if get(a, &view) != 10 { return 1 }
    if buf[0] != 0x68 || buf[9] != 0x69 { return 2 }

    // what the file system records
    const m = fs::metadata(a, true)
    if m.size != 10 || m.file_type != fs::FileType::File { return 3 }
    if fs::size(a) != 10 || !fs::exists(a) || fs::exists(b) { return 4 }
    if fs::file_type(OsStr::of("."), true) != fs::FileType::Dir { return 5 }

    // truncate and seek through the open handle
    var h = fs::open(a, fs::OpenOptions { read: true, write: true })
    fs::set_len(h.raw(), 4)
    fs::sync_all(h.raw())
    fs::sync_data(h.raw())
    if fs::handle_metadata(h.raw()).size != 4 { return 6 }
    if fs::seek(h.raw(), 1, fs::Whence::Start) != 1 { return 7 }
    handle::close(h)

    // create_new refuses a name that is there
    try {
        fs::open(a, fs::OpenOptions { write: true, create_new: true })
        return 8
    } catch e: AlreadyExists {
    }

    try {
        fs::open(OsStr::of("missing.txt"), fs::OpenOptions { read: true })
        return 9
    } catch e: NotFound {
    }

    // names: rename, a second name, a link
    fs::rename(a, b, false)
    if fs::exists(a) || !fs::exists(b) { return 10 }
    fs::hard_link(b, a)
    if fs::size(a) != 4 { return 11 }
    fs::symlink(OsStr::of("b.txt"), OsStr::of("l.txt"), false)
    if fs::read_link(OsStr::of("l.txt")).size() != 5 { return 12 }
    if fs::file_type(OsStr::of("l.txt"), false) != fs::FileType::Symlink { return 13 }
    if fs::copy(b, OsStr::of("c.txt")) != 4 { return 14 }

    // directories
    fs::create_dir(OsStr::of("d"), 0o755)
    var r = fs::DirReader::open(OsStr::of("."))
    var seen: usize = 0
    for e in r {
        if e.name.size() == 5 && e.file_type != null { seen += 1 }
    }
    if seen != 4 { return 15 }
    fs::remove_dir(OsStr::of("d"))

    // the current directory the libc emulates
    fs::set_current_dir(OsStr::of("."))
    if fs::canonicalize(b).size() != 11 { return 16 }

    fs::remove_file(a)
    fs::remove_file(b)
    fs::remove_file(OsStr::of("c.txt"))
    fs::remove_file(OsStr::of("l.txt"))
    if fs::exists(OsStr::of("l.txt")) { return 17 }
    return 0
}

fn main() -> i32 {
    // run with its output piped: none of the three is a terminal
    if tty::is_terminal(handle::stdin()) || tty::is_terminal(handle::stdout()) { return 50 }
    try {
        if tty::write_text(handle::stdout(), OsStr::of("wasi tty ok\n").bytes()) != 12 { return 51 }
        fs::set_current_dir(OsStr::of("/data"))
        return check()
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys %t.dir %t.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %s -o %t.wasm
// RUN: sh -c 'command -v wasmtime >/dev/null || { echo "no wasmtime: run skipped"; exit 0; }; wasmtime run --dir %t.dir::/data %t.wasm | grep -q "wasi tty ok"'
