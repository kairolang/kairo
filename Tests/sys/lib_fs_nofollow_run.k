// OpenOptions.nofollow and OpenOptions.directory: a link as the last component
// is refused, a link earlier in the path is followed, a path that is no
// directory raises NotADirectory, and no refused open makes or cuts a file.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn put(name: OsStr, text: [const u8;]) panic(FsError!) {
    var h = fs::open(
        name,
        fs::OpenOptions { write: true, create: true, truncate: true },
    )

    if handle::write(h.raw(), text) != text.size() {
        crash!("put: short write")
    }
}

// the kind of the IoError the open raises, null when it opens
fn refusal(dir: handle::RawHandle, name: OsStr, opts: fs::OpenOptions) panic(FsError!) -> ErrorKind? {
    try {
        var h = fs::open_at(dir, name, opts)
    } catch e: IoError {
        return e.kind
    }

    return null
}

fn opens(name: OsStr, opts: fs::OpenOptions, want: ErrorKind?) panic(FsError!) -> bool {
    return refusal(fs::cwd(), name, opts) == want
}

fn plain() panic(FsError!) -> i32 {
    const file = OsStr::of("file")
    const dir  = OsStr::of("dir")
    put(file, b"data")
    fs::create_dir(dir, 0o755)
    put(OsStr::of("dir/inner"), b"in")

    if !opens(file, fs::OpenOptions { nofollow: true }, null) {
        return 1
    }

    if !opens(dir, fs::OpenOptions { nofollow: true }, null) {
        return 2
    }

    if !opens(dir, fs::OpenOptions { directory: true }, null) {
        return 3
    }

    if !opens(dir, fs::OpenOptions { directory: true, nofollow: true }, null) {
        return 4
    }

    if !opens(
        file,
        fs::OpenOptions { directory: true },
        ErrorKind::NotADirectory,
    ) {
        return 5
    }

    if !opens(
        file,
        fs::OpenOptions { directory: true, nofollow: true },
        ErrorKind::NotADirectory,
    ) {
        return 6
    }

    try {
        fs::open(
            OsStr::of("missing"),
            fs::OpenOptions { directory: true, nofollow: true },
        )

        return 7
    } catch e: NotFound { }

    // a directory handle is what the next component is opened under
    var d = fs::open(dir, fs::OpenOptions { directory: true, nofollow: true })
    if refusal(d.raw(), OsStr::of("inner"), fs::OpenOptions { nofollow: true }) != null {
        return 8
    }

    // a separator asks for a directory under a handle too
    var here = fs::open(OsStr::of("."), fs::OpenOptions { directory: true })
    if refusal(here.raw(), OsStr::of("file/"), fs::OpenOptions { }) == null {
        return 24
    }

    if refusal(here.raw(), OsStr::of("dir/"), fs::OpenOptions { }) != null {
        return 25
    }

    // directory only reads: nothing is made or cut
    const bad      = ErrorKind::InvalidInput
    const new_name = OsStr::of("new")
    if !opens(dir, fs::OpenOptions { directory: true, write: true }, bad) {
        return 9
    }

    if !opens(dir, fs::OpenOptions { directory: true, append: true }, bad) {
        return 10
    }

    if !opens(
        file,
        fs::OpenOptions { directory: true, write: true, truncate: true },
        bad,
    ) {
        return 11
    }

    if !opens(
        new_name,
        fs::OpenOptions { directory: true, write: true, create: true },
        bad,
    ) {
        return 12
    }

    if !opens(
        new_name,
        fs::OpenOptions { directory: true, create_new: true },
        bad,
    ) {
        return 13
    }

    if fs::size(file) != 4 || fs::exists(new_name) {
        return 14
    }

    // a separator after a name asks the OS to follow, so nofollow takes none
    if !opens(OsStr::of("dir/"), fs::OpenOptions { nofollow: true }, bad) {
        return 15
    }

    if !opens(OsStr::of("dir/"), fs::OpenOptions { directory: true }, null) {
        return 16
    }

    // a root is no name; WASI preopens none
    eval if defined!(_WIN32) {
        if !opens(
            OsStr::of("C:\\"),
            fs::OpenOptions { nofollow: true, directory: true },
            null,
        ) {
            return 17
        }
    } else if !defined!(__wasi__) {
        if !opens(
            OsStr::of("/"),
            fs::OpenOptions { nofollow: true, directory: true },
            null,
        ) {
            return 17
        }
    }

    // nofollow with truncate still cuts, and with create still makes
    if !opens(
        file,
        fs::OpenOptions { nofollow: true, write: true, truncate: true },
        null,
    ) {
        return 18
    }

    if fs::size(file) != 0 {
        return 19
    }

    put(file, b"data")
    if !opens(
        file,
        fs::OpenOptions { nofollow: true, write: true, create: true, truncate: true },
        null,
    ) {
        return 20
    }

    if fs::size(file) != 0 {
        return 21
    }

    if !opens(
        new_name,
        fs::OpenOptions { nofollow: true, write: true, create: true, truncate: true },
        null,
    ) {
        return 22
    }

    if fs::size(new_name) != 0 {
        return 23
    }

    put(file, b"data")
    return 0
}

fn links() panic(FsError!) -> i32 {
    const loops    = ErrorKind::FilesystemLoop
    const not_dir  = ErrorKind::NotADirectory
    const file     = OsStr::of("file")
    const to_file  = OsStr::of("to_file")
    const to_dir   = OsStr::of("to_dir")
    const dangling = OsStr::of("dangling")
    try {
        fs::symlink(file, to_file, false)
    } catch e: PermissionDenied {
        // Windows without developer mode or the privilege makes no link
        return 0
    }

    fs::symlink(OsStr::of("dir"), to_dir, true)
    fs::symlink(OsStr::of("nowhere"), dangling, false)

    // the link is refused, and what it names is left alone
    if !opens(to_file, fs::OpenOptions { nofollow: true }, loops) {
        return 30
    }

    if !opens(
        to_file,
        fs::OpenOptions { nofollow: true, write: true, truncate: true },
        loops,
    ) {
        return 31
    }

    if !opens(
        to_file,
        fs::OpenOptions { nofollow: true, write: true, create: true },
        loops,
    ) {
        return 32
    }

    if !opens(
        to_file,
        fs::OpenOptions { nofollow: true, write: true, create: true, truncate: true },
        loops,
    ) {
        return 33
    }

    if fs::size(file) != 4 || fs::file_type(to_file, false) != fs::FileType::Symlink {
        return 34
    }

    if !opens(
        dangling,
        fs::OpenOptions { nofollow: true, write: true, create: true },
        loops,
    ) {
        return 35
    }

    if fs::exists(OsStr::of("nowhere")) {
        return 36
    }

    try {
        fs::open(
            to_file,
            fs::OpenOptions { nofollow: true, write: true, create_new: true },
        )

        return 37
    } catch e: AlreadyExists { }
    if !opens(to_dir, fs::OpenOptions { nofollow: true }, loops) {
        return 38
    }

    // with directory the link is first of all no directory
    if !opens(
        to_dir,
        fs::OpenOptions { nofollow: true, directory: true },
        not_dir,
    ) {
        return 39
    }

    if !opens(
        to_file,
        fs::OpenOptions { nofollow: true, directory: true },
        not_dir,
    ) {
        return 40
    }

    if !opens(
        OsStr::of("to_dir/"),
        fs::OpenOptions { nofollow: true },
        ErrorKind::InvalidInput,
    ) {
        return 41
    }

    // without nofollow a link is followed, and directory asks about the target
    if !opens(to_file, fs::OpenOptions { read: true }, null) {
        return 42
    }

    if !opens(to_dir, fs::OpenOptions { directory: true }, null) {
        return 43
    }

    if !opens(to_file, fs::OpenOptions { directory: true }, not_dir) {
        return 44
    }

    // only the last component: a link in the middle is followed
    if !opens(
        OsStr::of("to_dir/inner"),
        fs::OpenOptions { nofollow: true },
        null,
    ) {
        return 45
    }

    // the same under a directory handle, which Windows opens another way
    var here = fs::open(OsStr::of("."), fs::OpenOptions { directory: true })
    if refusal(
        here.raw(),
        to_file,
        fs::OpenOptions { nofollow: true, write: true, truncate: true },
    ) != loops {
        return 46
    }

    if refusal(
        here.raw(),
        to_dir,
        fs::OpenOptions { nofollow: true, directory: true },
    ) != not_dir {
        return 47
    }

    if refusal(
        here.raw(),
        OsStr::of("to_dir/inner"),
        fs::OpenOptions { nofollow: true },
    ) != null {
        return 48
    }

    if fs::size(file) != 4 {
        return 49
    }

    // create_new makes nothing through a link, with nofollow or without
    try {
        fs::open(dangling, fs::OpenOptions { write: true, create_new: true })
        return 50
    } catch e: AlreadyExists { }
    try {
        var h = fs::open_at(
            here.raw(),
            dangling,
            fs::OpenOptions { write: true, create_new: true },
        )

        return 51
    } catch e: AlreadyExists { }
    if fs::exists(OsStr::of("nowhere")) {
        return 52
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
