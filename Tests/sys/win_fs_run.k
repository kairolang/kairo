// What sys::fs does that only a Windows program meets, run under Wine: names
// (rename, a second name, symbolic links in both kinds), the read-only
// attribute as the mode and as a file `remove_file` still removes, the
// directory listing, and paths past MAX_PATH written relative, absolute and
// with "." and ".." parts, which the `\\?\` prefix would otherwise leave
// unresolved.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn put(name: OsStr, text: [const u8;]) panic(FsError!) {
    var h = fs::open(name, fs::OpenOptions { write: true, create: true, truncate: true })
    var done: usize = 0
    while done < text.size() {
        done += handle::write(h.raw(), text[done..text.size()])
    }
}

// `b` after `a`
fn cat(@inout a: [u8], b: [const u8;]) {
    for var i: usize = 0; i < b.size(); ++i {
        a.push(b[i])
    }
}

// a view of the bytes in `a`
fn name(const a: [u8]) -> OsStr {
    var view: [const u8;] = a
    return OsStr::from_bytes(view)
}

fn names() panic(FsError!) -> i32 {
    put(OsStr::of("a.txt"), b"abcd")
    fs::rename(OsStr::of("a.txt"), OsStr::of("b.txt"), false)
    if fs::exists(OsStr::of("a.txt")) || fs::size(OsStr::of("b.txt")) != 4 { return 1 }

    // no_replace: a name that is there is AlreadyExists, else the file moves
    put(OsStr::of("c.txt"), b"x")
    try {
        fs::rename(OsStr::of("c.txt"), OsStr::of("b.txt"), true)
        return 2
    } catch e: AlreadyExists {
    }
    fs::rename(OsStr::of("c.txt"), OsStr::of("b.txt"), false)
    if fs::size(OsStr::of("b.txt")) != 1 { return 3 }

    fs::hard_link(OsStr::of("b.txt"), OsStr::of("h.txt"))
    if fs::size(OsStr::of("h.txt")) != 1 { return 4 }
    fs::remove_file(OsStr::of("h.txt"))
    if !fs::exists(OsStr::of("b.txt")) { return 5 }
    return 0
}

fn links() panic(FsError!) -> i32 {
    try {
        fs::symlink(OsStr::of("b.txt"), OsStr::of("l.txt"), false)
    } catch e: PermissionDenied {
        // no developer mode or privilege: the call said so, which is its contract
        return 0
    }

    if fs::file_type(OsStr::of("l.txt"), false) != fs::FileType::Symlink { return 10 }
    if fs::file_type(OsStr::of("l.txt"), true) != fs::FileType::File { return 11 }
    // Wine hands back the target made absolute, so only its end is compared
    const to = fs::read_link(OsStr::of("l.txt"))
    if to.size() < 5 || to.bytes()[(to.size() - 5)..to.size()] != b"b.txt" { return 12 }

    fs::create_dir(OsStr::of("target"), 0o755)
    fs::symlink(OsStr::of("target"), OsStr::of("dl"), true)
    if fs::file_type(OsStr::of("dl"), false) != fs::FileType::Symlink { return 13 }
    if fs::file_type(OsStr::of("dl"), true) != fs::FileType::Dir { return 14 }
    // a link to a directory goes by remove_dir, a link to a file by remove_file
    fs::remove_dir(OsStr::of("dl"))
    fs::remove_file(OsStr::of("l.txt"))
    fs::remove_dir(OsStr::of("target"))
    if fs::exists(OsStr::of("dl")) || fs::exists(OsStr::of("l.txt")) { return 15 }
    return 0
}

fn read_only() panic(FsError!) -> i32 {
    put(OsStr::of("ro.txt"), b"ro")
    fs::set_mode(OsStr::of("ro.txt"), 0o444)
    if fs::metadata(OsStr::of("ro.txt"), true).mode != 0o444 { return 20 }
    // the read-only file cannot be opened for writing
    try {
        fs::open(OsStr::of("ro.txt"), fs::OpenOptions { write: true })
        return 21
    } catch e: PermissionDenied {
    }
    // POSIX removes it all the same, so the bit does not stop remove_file
    fs::remove_file(OsStr::of("ro.txt"))
    if fs::exists(OsStr::of("ro.txt")) { return 22 }
    return 0
}

fn listing() panic(FsError!) -> i32 {
    fs::create_dir(OsStr::of("ld"), 0o755)
    put(OsStr::of("ld/f1"), b"1")
    put(OsStr::of("ld/f2"), b"22")
    fs::create_dir(OsStr::of("ld/sub"), 0o755)
    var files: i32 = 0
    var dirs: i32 = 0
    var dots: i32 = 0
    var reader = fs::DirReader::open(OsStr::of("ld"))
    for e in reader {
        if e.name.size() <= 2 && e.name.bytes()[0] == 0x2E { dots += 1 }
        if e.file_type == fs::FileType::Dir { dirs += 1 } else { files += 1 }
    }
    if files != 2 || dirs != 1 || dots != 0 { return 30 }

    fs::remove_file(OsStr::of("ld/f1"))
    fs::remove_file(OsStr::of("ld/f2"))
    // a directory with something in it refuses to go
    try {
        fs::remove_dir(OsStr::of("ld"))
        return 31
    } catch e: IoError {
        if e.kind != ErrorKind::DirectoryNotEmpty { return 32 }
    }
    fs::remove_dir(OsStr::of("ld/sub"))
    fs::remove_dir(OsStr::of("ld"))
    return 0
}

// A directory name of 61 bytes, so four of them and a file name pass 260.
eval PART: string = "0123456789012345678901234567890123456789012345678901234567890"

fn long_path() panic(FsError!) -> i32 {
    // relative: the program's directory plus these parts is past MAX_PATH
    var rel: [u8] = []
    cat(&rel, PART.bytes())
    fs::create_dir(name(rel), 0o755)
    for var i: i32 = 0; i < 4; ++i {
        cat(&rel, b"/")
        cat(&rel, PART.bytes())
        fs::create_dir(name(rel), 0o755)
    }

    const dir_len = rel.size()
    cat(&rel, b"/file.txt")
    if rel.size() < 261 { return 40 }
    put(name(rel), b"deep")
    if fs::size(name(rel)) != 4 || !fs::exists(name(rel)) { return 41 }

    // the same file through "." and ".." parts
    var odd: [u8] = []
    cat(&odd, PART.bytes())
    for var i: i32 = 0; i < 4; ++i {
        cat(&odd, b"/./")
        cat(&odd, PART.bytes())
    }

    cat(&odd, b"/../")
    cat(&odd, PART.bytes())
    cat(&odd, b"/file.txt")
    if fs::size(name(odd)) != 4 { return 42 }

    // the absolute form, which canonicalize gives
    const full = fs::canonicalize(name(rel))
    if full.size() <= rel.size() { return 43 }
    if fs::size(full.as_os_str()) != 4 { return 44 }

    // listing the long directory
    var dir: [u8] = []
    for var i: usize = 0; i < dir_len; ++i {
        dir.push(rel[i])
    }

    var seen: i32 = 0
    var reader = fs::DirReader::open(name(dir))
    for e in reader {
        if e.name.size() == 8 { seen += 1 }
    }
    if seen != 1 { return 45 }

    // a rename inside it, then the whole tree goes
    var moved: [u8] = []
    cat(&moved, name(dir).bytes())
    cat(&moved, b"/moved.txt")
    fs::rename(name(rel), name(moved), false)
    if fs::exists(name(rel)) || !fs::exists(name(moved)) { return 46 }
    fs::remove_file(name(moved))
    for var i: i32 = 0; i < 5; ++i {
        fs::remove_dir(name(dir))
        if dir.size() <= 61 { break }
        for var k: i32 = 0; k < 62; ++k {
            dir.pop()
        }
    }
    if fs::exists(OsStr::of(PART)) { return 47 }
    return 0
}

fn check() panic(FsError!) -> i32 {
    var r = names()
    if r == 0 { r = links() }
    if r == 0 { r = read_only() }
    if r == 0 { r = listing() }
    if r == 0 { r = long_path() }
    return r
}

fn main() -> i32 {
    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null { return 100 }
    try {
        fs::set_current_dir(dir.as_os_str())
        return check()
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target=x86_64-windows-gnu %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %wine %t.exe
