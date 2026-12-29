// sys::fs on UEFI, through the Simple File System and File protocols of the
// volume the image was loaded from: a file put on the volume is read, a
// directory and files are made, written, moved, listed and removed, and the
// errors a hosted target raises come out the same. What the image leaves
// on the volume is listed after the run; only a fresh file's bytes are
// compared there, since QEMU's FAT view writes a reused cluster back with
// the size of the file that had it before.

import os::uefi::image as uefi_image
import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn read_all(path: string) panic(FsError!) -> string {
    var f = fs::open(OsStr::of(path), fs::OpenOptions { read: true })
    var buf: [u8; 128]
    var view: [u8;] = buf[0..128]
    const n = handle::read(f.raw(), &view)
    return string::from_utf8(view[0..n]) ?? "<not utf-8>"
}

fn check() panic(FsError!) {
    say(f"read: {read_all("/in.txt")}")
    const m = fs::metadata(OsStr::of("in.txt"), true)
    say(f"size {m.size} file {m.file_type == fs::FileType::File} mode {m.mode} dated {m.modified > 0}")

    fs::create_dir(OsStr::of("/out"), 0o777)
    say(f"out is a dir: {fs::file_type(OsStr::of("out"), true) == fs::FileType::Dir}")
    try {
        fs::create_dir(OsStr::of("out"), 0o777)
        say("create_dir twice: no error")
    } catch e: AlreadyExists {
        say("create_dir twice: AlreadyExists")
    }

    var f = fs::open(OsStr::of("out/a.txt"), fs::OpenOptions { write: true, create: true })
    handle::write(f.raw(), OsStr::of("0123456789").bytes())
    say(f"seek end {fs::seek(f.raw(), 0, fs::Whence::End)}, start+3 {fs::seek(f.raw(), 3, fs::Whence::Start)}")
    handle::write(f.raw(), OsStr::of("xy").bytes())
    fs::set_len(f.raw(), 8)
    fs::sync_all(f.raw())
    fs::set_times(f.raw(), null, 1700000000 * 1000000000)
    say(f"handle size {fs::handle_metadata(f.raw()).size}, modified {fs::handle_metadata(f.raw()).modified / 1000000000}")
    handle::close(f)
    say(f"a.txt: {read_all("out/a.txt")}")

    try {
        fs::open(OsStr::of("out/a.txt"), fs::OpenOptions { write: true, create_new: true })
        say("create_new: no error")
    } catch e: AlreadyExists {
        say("create_new on a file: AlreadyExists")
    }
    try {
        fs::open(OsStr::of("missing.txt"), fs::OpenOptions { read: true })
        say("missing: no error")
    } catch e: NotFound {
        say("missing: NotFound")
    }

    fs::rename(OsStr::of("out/a.txt"), OsStr::of("/out/b.txt"), false)
    say(f"renamed: a {fs::exists(OsStr::of("out/a.txt"))}, b {fs::exists(OsStr::of("out/b.txt"))}")
    var c = fs::open(OsStr::of("out/c.txt"), fs::OpenOptions { write: true, create: true })
    handle::close(c)
    try {
        fs::rename(OsStr::of("out/c.txt"), OsStr::of("out/b.txt"), true)
        say("no_replace: no error")
    } catch e: AlreadyExists {
        say("no_replace onto b: AlreadyExists")
    }
    fs::rename(OsStr::of("out/c.txt"), OsStr::of("out/b.txt"), false)
    say(f"replaced: b is {fs::size(OsStr::of("out/b.txt"))} bytes")

    var w = fs::open(OsStr::of("out/w.txt"), fs::OpenOptions { write: true, create: true })
    handle::write(w.raw(), OsStr::of("kept").bytes())
    handle::close(w)

    // append: every write lands at the end, after another handle grew the
    // file and after a seek back to the start
    var log = fs::open(OsStr::of("out/log.txt"), fs::OpenOptions { write: true, create: true })
    handle::write(log.raw(), OsStr::of("ab").bytes())
    var app = fs::open(OsStr::of("out/log.txt"), fs::OpenOptions { append: true })
    handle::write(log.raw(), OsStr::of("cd").bytes())
    handle::write(app.raw(), OsStr::of("ef").bytes())
    fs::seek(app.raw(), 0, fs::Whence::Start)
    handle::write(app.raw(), OsStr::of("gh").bytes())
    handle::close(log)
    handle::close(app)
    say(f"appended: {read_all("out/log.txt")}")

    var names = 0
    for e in fs::DirReader::open(OsStr::of("out")) {
        names += 1
        say(f"entry {to_string(e.name) ?? "?"} {e.file_type == fs::FileType::File}")
    }
    say(f"entries {names}")

    fs::set_current_dir(OsStr::of("out"))
    say(f"cwd {fs::current_dir().to_string() ?? "?"}, canonical {fs::canonicalize(OsStr::of("../in.txt")).to_string() ?? "?"}")
    say(f"relative w.txt: {read_all("w.txt")}")
    fs::set_current_dir(OsStr::of("/"))

    try {
        fs::remove_dir(OsStr::of("out"))
        say("remove_dir of a full one: no error")
    } catch e: IoError {
        say(f"remove_dir of a full one: {e.kind == ErrorKind::DirectoryNotEmpty}")
    }
    try {
        fs::remove_file(OsStr::of("out"))
        say("remove_file of a dir: no error")
    } catch e: IoError {
        say(f"remove_file of a dir: {e.kind == ErrorKind::IsADirectory}")
    }
    fs::remove_file(OsStr::of("out/b.txt"))
    say(f"removed b: {!fs::exists(OsStr::of("out/b.txt"))}")
    say(f"copied {fs::copy(OsStr::of("in.txt"), OsStr::of("out/copy.txt"))} bytes")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    try {
        check()
        say("fs done")
    } catch e: IoError {
        say(f"failed: IoError code {e.code}")
    } catch e: NotFound {
        say(f"failed: NotFound code {e.code}")
    } catch {
        say("failed")
    }
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: read: hello from the volume
// CHECK: size 22 file true mode 438 dated true
// CHECK-NEXT: out is a dir: true
// CHECK-NEXT: create_dir twice: AlreadyExists
// CHECK-NEXT: seek end 10, start+3 3
// CHECK-NEXT: handle size 8, modified 1700000000
// CHECK-NEXT: a.txt: 012xy567
// CHECK-NEXT: create_new on a file: AlreadyExists
// CHECK-NEXT: missing: NotFound
// CHECK-NEXT: renamed: a false, b true
// CHECK-NEXT: no_replace onto b: AlreadyExists
// CHECK-NEXT: replaced: b is 0 bytes
// CHECK-NEXT: appended: abcdefgh
// CHECK-DAG: entry b.txt true
// CHECK-DAG: entry w.txt true
// CHECK-DAG: entry log.txt true
// CHECK: entries 3
// CHECK-NEXT: cwd /out, canonical /in.txt
// CHECK-NEXT: relative w.txt: kept
// CHECK-NEXT: remove_dir of a full one: true
// CHECK-NEXT: remove_file of a dir: true
// CHECK-NEXT: removed b: true
// CHECK-NEXT: copied 22 bytes
// CHECK-NEXT: fs done
// VOLUME: copy.txt
// VOLUME-NEXT: log.txt
// VOLUME-NEXT: w.txt
// COPY: hello from the volume

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.vol
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --files %S/inputs --keep %t.vol | %FileCheck %s %}
// RUN: %if uefi-run-x86_64 %{ ls %t.vol/out | %FileCheck %s --check-prefix=VOLUME %}
// RUN: %if uefi-run-x86_64 %{ cat %t.vol/out/copy.txt | %FileCheck %s --check-prefix=COPY %}
