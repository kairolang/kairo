// sys::fs::create_dir_at: a directory made under a directory handle stays
// under the directory the handle holds, whatever its path names by then. An
// entry that is there, a link included, is AlreadyExists and is not followed.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn put(name: OsStr, text: [const u8;]) panic(FsError!) {
    var h = fs::open(name, fs::OpenOptions { write: true, create: true })
    if handle::write(h.raw(), text) != text.size() {
        crash!("put: short write")
    }
}

fn held(name: OsStr) panic(FsError!) -> handle::Handle {
    return fs::open(name, fs::OpenOptions { directory: true })
}

// whether making `name` under `dir` raises AlreadyExists
fn taken(dir: handle::RawHandle, name: OsStr) panic(FsError!) -> bool {
    try {
        fs::create_dir_at(dir, name, 0o755)
    } catch e: AlreadyExists {
        return true
    }

    return false
}

// whether making `name` under `dir` raises NotADirectory
fn no_dir(dir: handle::RawHandle, name: OsStr) panic(FsError!) -> bool {
    try {
        fs::create_dir_at(dir, name, 0o755)
    } catch e: IoError {
        return e.kind == ErrorKind::NotADirectory
    }

    return false
}

fn is_dir(name: OsStr) panic(FsError!) -> bool {
    return fs::file_type(name, true) == fs::FileType::Dir
}

fn plain() panic(FsError!) -> i32 {
    fs::create_dir(OsStr::of("dir"), 0o755)
    put(OsStr::of("dir/file"), b"data")
    var d = held(OsStr::of("dir"))
    fs::create_dir_at(d.raw(), OsStr::of("sub"), 0o755)
    if !is_dir(OsStr::of("dir/sub")) {
        return 1
    }

    if !taken(d.raw(), OsStr::of("sub")) || !taken(d.raw(), OsStr::of("file")) {
        return 2
    }

    // a separator at the end changes nothing
    if !taken(d.raw(), OsStr::of("sub/")) || !taken(d.raw(), OsStr::of("file/")) {
        return 3
    }

    fs::create_dir_at(d.raw(), OsStr::of("closed/"), 0o755)
    fs::create_dir(OsStr::of("top/"), 0o755)
    if !is_dir(OsStr::of("dir/closed")) || !is_dir(OsStr::of("top")) {
        return 4
    }

    if !taken(fs::cwd(), OsStr::of("top")) || !taken(fs::cwd(), OsStr::of("dir/file")) {
        return 5
    }

    // "." and ".." resolve as in any path; a WASI runtime lets no path under
    // a handle lead out of it
    if !taken(d.raw(), OsStr::of(".")) {
        return 6
    }

    eval if !defined!(__wasi__) {
        if !taken(d.raw(), OsStr::of("..")) {
            return 12
        }
    }

    eval if defined!(__wasi__) {
        try {
            fs::create_dir_at(d.raw(), OsStr::of("../escaped"), 0o755)
            return 13
        } catch e: PermissionDenied { }
    }

    fs::create_dir_at(d.raw(), OsStr::of("sub/../dotted"), 0o755)
    if !is_dir(OsStr::of("dir/dotted")) {
        return 7
    }

    // an absolute path takes no notice of the handle
    const top        = fs::canonicalize(OsStr::of("top"))
    var   full: [u8] = []
    for c in top.bytes() {
        full.push(c)
    }

    // the canonical form on Windows is verbatim, where "/" separates nothing
    var tail = OsStr::of("/absolute")
    eval if defined!(_WIN32) {
        tail = OsStr::of("\\absolute")
    }

    for c in tail.bytes() {
        full.push(c)
    }

    var view: [const u8;] = full
    fs::create_dir_at(d.raw(), OsStr::from_bytes(view), 0o755)
    if !is_dir(OsStr::of("top/absolute")) {
        return 8
    }

    try {
        fs::create_dir_at(d.raw(), OsStr::of("missing/child"), 0o755)
        return 9
    } catch e: NotFound { }

    // a handle that is no directory
    var f = fs::open(OsStr::of("dir/file"), fs::OpenOptions { })
    if !no_dir(f.raw(), OsStr::of("under")) {
        return 10
    }

    if !no_dir(f.raw(), OsStr::of("./under")) {
        return 11
    }

    return 0
}

fn links() panic(FsError!) -> i32 {
    try {
        fs::symlink(OsStr::of("gone"), OsStr::of("dir/dangling"), false)
    } catch e: PermissionDenied {
        // Windows without developer mode or the privilege makes no link
        return 0
    }

    fs::symlink(OsStr::of("sub"), OsStr::of("dir/linked"), true)
    var d = held(OsStr::of("dir"))

    // a link is an entry that is there, and nothing is made where it points
    if !taken(d.raw(), OsStr::of("dangling")) || !taken(d.raw(), OsStr::of("linked")) {
        return 20
    }

    if !taken(d.raw(), OsStr::of("dangling/")) || !taken(fs::cwd(), OsStr::of("dir/dangling")) {
        return 21
    }

    if fs::exists(OsStr::of("dir/gone")) {
        return 22
    }

    // the point of the handle: its path now leads elsewhere
    fs::create_dir(OsStr::of("held"), 0o755)
    fs::create_dir(OsStr::of("other"), 0o755)
    var h = held(OsStr::of("held"))
    fs::rename(OsStr::of("held"), OsStr::of("moved"), false)
    fs::symlink(OsStr::of("other"), OsStr::of("held"), true)
    fs::create_dir_at(h.raw(), OsStr::of("made"), 0o755)
    if !is_dir(OsStr::of("moved/made")) || fs::exists(OsStr::of("other/made")) {
        return 23
    }

    // the path form follows what is there now
    fs::create_dir(OsStr::of("held/by_path"), 0o755)
    if !is_dir(OsStr::of("other/by_path")) {
        return 24
    }

    return 0
}

fn check() panic(FsError!) -> i32 {
    const r = plain()
    if r != 0 {
        return r
    }

    return links()
}

fn main() -> i32 {
    // a WASI runtime preopens the directory as /data
    var dir: OsString = OsString::from_bytes(b"/data")
    eval if !defined!(__wasi__) {
        const named: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
        if named == null {
            return 100
        }

        dir = OsString::from_bytes(named.as_os_str().bytes())
    }

    try {
        fs::set_current_dir(dir.as_os_str())
        return check()
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %t.exe
