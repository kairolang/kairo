// A rename that is refused leaves what its target names as it was, and a
// rename of an entry onto itself, by another case of its name too, keeps it.
// (The UEFI and BIOS runs: uefi/rename_keep_run.k, legacy_fs/rename_keep_run.k.)

import std::fs
import std::io
import sys::error::*
import sys::fs as sys_fs
import sys::os_str::OsStr

fn put(const p: string, const text: string) {
    fs::write(p, text.bytes())
}

fn mkdir(const p: string) {
    try {
        sys_fs::create_dir(OsStr::of(p), 0o755)
    } catch { }
}

// 1 when the rename does not answer `ok`, or `at` does not then hold `text`
fn mv(const from: string,
      const to:   string,
      no_replace: bool,
      ok:         bool,
      const at:   string,
      const text: string) -> i32 {
    var done = true
    try {
        sys_fs::rename(OsStr::of(from), OsStr::of(to), no_replace)
    } catch {
        done = false
    }

    const now = fs::read_to_string(at) ?? "GONE"
    if done == ok && now == text {
        return 0
    }

    io::println(f"rename '{from}' '{to}': done {done}, {at} holds {now}")
    return 1
}

// 1 when the rename does not raise the error `kind`, or `to` is not then
// still the directory or the file it was
fn refused(const from: string, const to: string, kind: ErrorKind, is_dir: bool) -> i32 {
    var raised = false
    try {
        sys_fs::rename(OsStr::of(from), OsStr::of(to), false)
    } catch e: IoError {
        raised = e.kind == kind
    } catch { }

    var same = false
    try {
        same = (sys_fs::file_type(OsStr::of(to), true) == sys_fs::FileType::Dir) == is_dir
    } catch { }

    if raised && same {
        return 0
    }

    io::println(
        f"rename '{from}' '{to}': right error {raised}, target kept {same}",
    )

    return 1
}

fn main() -> i32 {
    var wrong: i32 = 0
    put("keep", "precious")
    wrong += mv("missing", "keep", false, false, "keep", "precious")
    wrong += mv("", "keep", false, false, "keep", "precious")
    wrong += mv("missing", "keep", true, false, "keep", "precious")
    wrong += mv("keep", "keep", false, true, "keep", "precious")

    put("a", "new")
    wrong += mv("a", "keep", true, false, "keep", "precious")
    wrong += mv("a", "keep", false, true, "keep", "new")

    // a directory into its own file
    mkdir("d")
    put("d/x", "child")
    wrong += mv("d", "d/x", false, false, "d/x", "child")

    // across directories
    mkdir("o")
    put("o/p", "old")
    wrong += mv("d/x", "o/p", false, true, "o/p", "child")

    // a directory onto an empty one, and onto one with an entry
    mkdir("e")
    wrong += mv("o", "e", false, true, "e/p", "child")
    mkdir("g")
    wrong += mv("g", "e", false, false, "e/p", "child")

    // a file and a directory do not replace each other
    mkdir("h")
    put("f", "file")
    wrong += refused("f", "h", ErrorKind::IsADirectory, true)
    wrong += refused("h", "f", ErrorKind::NotADirectory, false)
    wrong += refused("f", "e", ErrorKind::IsADirectory, true)
    wrong += refused("g", "e", ErrorKind::DirectoryNotEmpty, true)
    wrong += mv("f", "f", false, true, "f", "file")
    wrong += mv("f", "F", false, true, "F", "file")
    wrong += mv("e/p", "e/p", false, true, "e/p", "child")
    wrong += mv("e", "e", false, true, "e/p", "child")
    wrong += mv("e", "E", false, true, "E/p", "child")

    // a directory onto its own empty child
    mkdir("s")
    mkdir("s/sub")
    wrong += refused("s", "s/sub", ErrorKind::InvalidInput, true)
    mkdir("s/sub/low")
    wrong += refused("s", "s/sub/low", ErrorKind::InvalidInput, true)

    io::println(f"rename keeps: {wrong} wrong")
    io::println("rename keeps done")
    return wrong
}

// CHECK: rename keeps: 0 wrong

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -A SC392 -o %t.exe
// RUN: cd %t.dir && %t.exe | %FileCheck %s
