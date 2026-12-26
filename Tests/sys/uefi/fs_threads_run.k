// sys::fs on UEFI under threads, where every file call is one trip through
// the firmware gate. Three phases, each with its threads at once:
//   appends:    three threads, each with its own append handle on one file,
//               write 240 records; every record must be in the file once (an
//               append made of a seek to the end and a write, as two gate
//               calls, lets another thread's write land in between);
//   positional: two threads read_at different ranges of one shared handle
//               while the handle's position stays where it was (the same
//               hazard: seek, read and seek back);
//   directory:  one thread changes the current directory over and over while
//               another reads it, and it is always one of the two it was set
//               to.
// Before ExitBootServices the threads of a UEFI image switch only when they
// wait, sleep or yield, so these steps pass on a sys that locks nothing; they
// pin the calls that now make each step one gate call, for the day the boot
// core is preempted or a second core runs threads.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::osthread

eval RECORDS: i32 = 240

static ended: u32 = 0
static bad:   u32 = 0
static shared: handle::RawHandle

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn fail() {
    __builtin_atomic_fetch_add(&bad, 1, MemoryOrder::Relaxed)
}

fn done() {
    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Release)
}

// ----- appends

fn appender(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    try {
        var h = fs::open(OsStr::of("/log.bin"), fs::OpenOptions { append: true })
        for var i: i32 = 0; i < RECORDS; ++i {
            var rec: [u8; 8]
            rec[0] = 0x54
            rec[1] = 0x30 + k as u8
            rec[2] = 0x30 + (i / 100) as u8
            rec[3] = 0x30 + ((i / 10) % 10) as u8
            rec[4] = 0x30 + (i % 10) as u8
            rec[5] = 0x2E
            rec[6] = 0x2E
            rec[7] = 0x0A
            const view: [const u8;] = rec[0..8]
            if handle::write(h.raw(), view) != 8 {
                fail()
            }
        }

        handle::close(h)
    } catch {
        fail()
    }

    done()
}

// ----- positional reads

fn reader(arg: unsafe *void) {
    const first = unsafe (arg as usize)
    for var r: u32 = 0; r < 150; ++r {
        var buf: [u8; 8]
        var view: [u8;] = buf[0..8]
        try {
            if handle::read_at(shared, &view, first as u64) != 8 {
                fail()
            }
        } catch {
            fail()
        }

        for var j: usize = 0; j < 8; ++j {
            if buf[j] != (first + j) as u8 {
                fail()
            }
        }
    }

    done()
}

// ----- the current directory

fn flipper(arg: unsafe *void) {
    for var r: u32 = 0; r < 100; ++r {
        try {
            fs::set_current_dir(OsStr::of(if r % 2 == 0 => "/d1" else => "/directory2"))
        } catch {
            fail()
        }
    }

    done()
}

fn watcher(arg: unsafe *void) {
    for var r: u32 = 0; r < 100; ++r {
        try {
            const d = fs::current_dir().to_string() ?? "?"
            if d != "/" && d != "/d1" && d != "/directory2" {
                fail()
            }
        } catch {
            fail()
        }
    }

    done()
}

fn run3(f: unsafe fn(unsafe *void), g: unsafe fn(unsafe *void), h: unsafe fn(unsafe *void)) panic(SpawnError!) {
    var a = unsafe osthread::create(f, unsafe (1 as usize as unsafe *void), osthread::Options {})
    var b = unsafe osthread::create(g, unsafe (2 as usize as unsafe *void), osthread::Options {})
    var c = unsafe osthread::create(h, unsafe (3 as usize as unsafe *void), osthread::Options {})
    osthread::join(a)
    osthread::join(b)
    osthread::join(c)
}

fn check() panic(FsError!, SpawnError!) {
    // appends
    var log = fs::open(OsStr::of("/log.bin"), fs::OpenOptions { write: true, create: true, truncate: true })
    handle::close(log)
    run3(appender, appender, appender)
    var seen: [u8; 1024]
    var size: usize = 0
    var dup  = 0
    var rd = fs::open(OsStr::of("/log.bin"), fs::OpenOptions { read: true })
    loop {
        var buf: [u8; 8]
        var view: [u8;] = buf[0..8]
        const n = handle::read(rd.raw(), &view)
        if n == 0 {
            break
        }

        size += n
        if n == 8 && buf[0] == 0x54 && buf[1] >= 0x31 && buf[1] <= 0x33 && buf[2] >= 0x30 && buf[3] >= 0x30 && buf[4] >= 0x30 {
            const rec  = (buf[2] - 0x30) as usize * 100 + (buf[3] - 0x30) as usize * 10 + (buf[4] - 0x30) as usize
            const slot = (buf[1] - 0x31) as usize * 256 + rec
            if slot < 768 {
                if seen[slot] != 0 {
                    dup += 1
                }

                seen[slot] = 1
            }
        }
    }

    handle::close(rd)
    var lost = 0
    for var k: usize = 0; k < 3; ++k {
        for var i: usize = 0; i < RECORDS as usize; ++i {
            if seen[k * 256 + i] == 0 {
                lost += 1
            }
        }
    }

    say(f"appends: {size} bytes, {lost} records lost, {dup} twice, {bad} failed calls")

    // positional reads of one handle
    var pat = fs::open(OsStr::of("/pat.bin"), fs::OpenOptions { write: true, read: true, create: true, truncate: true })
    var bytes: [u8; 256]
    for var i: usize = 0; i < 256; ++i {
        bytes[i] = i as u8
    }

    const all: [const u8;] = bytes[0..256]
    handle::write(pat.raw(), all)
    fs::seek(pat.raw(), 20, fs::Whence::Start)
    shared = pat.raw()
    __builtin_atomic_store(&bad, 0, MemoryOrder::Relaxed)
    var a = unsafe osthread::create(reader, unsafe (8 as usize as unsafe *void), osthread::Options {})
    var b = unsafe osthread::create(reader, unsafe (100 as usize as unsafe *void), osthread::Options {})
    osthread::join(a)
    osthread::join(b)
    say(f"positional: position {fs::seek(pat.raw(), 0, fs::Whence::Current)}, {bad} wrong reads")
    handle::close(pat)

    // the current directory
    fs::create_dir(OsStr::of("/d1"), 0o777)
    fs::create_dir(OsStr::of("/directory2"), 0o777)
    __builtin_atomic_store(&bad, 0, MemoryOrder::Relaxed)
    var c = unsafe osthread::create(flipper, unsafe (0 as usize as unsafe *void), osthread::Options {})
    var d = unsafe osthread::create(watcher, unsafe (0 as usize as unsafe *void), osthread::Options {})
    var e = unsafe osthread::create(watcher, unsafe (0 as usize as unsafe *void), osthread::Options {})
    osthread::join(c)
    osthread::join(d)
    osthread::join(e)
    say(f"directory: {bad} odd readings")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    try {
        check()
    } catch {
        say("failed")
    }

    say("fs threads done")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }

    return EFI_SUCCESS
}

// CHECK:      appends: 5760 bytes, 0 records lost, 0 twice, 0 failed calls
// CHECK-NEXT: positional: position 20, 0 wrong reads
// CHECK-NEXT: directory: 0 odd readings
// CHECK-NEXT: fs threads done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.files && mkdir -p %t.files
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --files %t.files --scratch --until "fs threads done" | %FileCheck %s %}
