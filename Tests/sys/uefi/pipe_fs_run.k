// A pipe end of sys::pipe with no OS. poll::read_nonblocking and
// write_nonblocking answer from the ring: null when it is empty or full,
// its bytes otherwise, and BrokenPipe once the read end is closed. Beside
// the calls that take a file: fs::seek, set_len and sync_data raise
// InvalidInput, as a POSIX pipe does; handle_metadata describes a pipe
// (Other, 0 bytes) and set_times changes nothing; a pipe end as the
// directory of open_at raises NotADirectory. Run on UEFI here and on a legacy
// BIOS by Tests/sys/legacy/pipe_fs_run.k.

eval if defined!(__UEFI__) {
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::pipe
import sys::poll

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn check() panic(FsError!, SpawnError!) {
    var q = pipe::create(true)
    var buf: [u8; 8]
    var view: [u8;] = buf[0..8]
    say(f"empty read now: null {poll::read_nonblocking(q.read.raw(), &view) == null}")
    handle::write(q.write.raw(), OsStr::of("ab").bytes())
    const n = poll::read_nonblocking(q.read.raw(), &view) ?? 99
    say(f"read now: {n}: {string::from_utf8(view[0..n]) ?? "?"}")
    var big = [u8]::with_size(4096)
    say(f"filled {handle::write(q.write.raw(), big)}")
    say(f"full write now: null {poll::write_nonblocking(q.write.raw(), OsStr::of("x").bytes()) == null}")
    var r = q.read
    handle::close(r)
    try {
        poll::write_nonblocking(q.write.raw(), OsStr::of("x").bytes())
        say("write now to a closed reader: no error")
    } catch e: IoError {
        say(f"write now to a closed reader: BrokenPipe {e.kind == ErrorKind::BrokenPipe}")
    }

    var p = pipe::create(false)
    try {
        fs::seek(p.read.raw(), 0, fs::Whence::Start)
        say("seek: no error")
    } catch e: IoError {
        say(f"seek: InvalidInput {e.kind == ErrorKind::InvalidInput}")
    }

    try {
        fs::set_len(p.write.raw(), 0)
        say("set_len: no error")
    } catch e: IoError {
        say(f"set_len: InvalidInput {e.kind == ErrorKind::InvalidInput}")
    }

    try {
        fs::sync_data(p.write.raw())
        say("sync_data: no error")
    } catch e: IoError {
        say(f"sync_data: InvalidInput {e.kind == ErrorKind::InvalidInput}")
    }

    const md = fs::handle_metadata(p.read.raw())
    say(f"metadata: Other {md.file_type == fs::FileType::Other}, {md.size} bytes")
    fs::set_times(p.read.raw(), 0, 0)
    say("set_times: no error")
    try {
        fs::open_at(p.read.raw(), OsStr::of("x"), fs::OpenOptions { read: true })
        say("open_at: no error")
    } catch e: IoError {
        say(f"open_at: NotADirectory {e.kind == ErrorKind::NotADirectory}")
    }
}

fn run() {
    try {
        check()
        say("pipe fs done")
    } catch {
        say("failed")
    }
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        run()
        unsafe {
            st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
        }
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        run()
        return 0
    }
}

// CHECK: empty read now: null true
// CHECK-NEXT: read now: 2: ab
// CHECK-NEXT: filled 4096
// CHECK-NEXT: full write now: null true
// CHECK-NEXT: write now to a closed reader: BrokenPipe true
// CHECK-NEXT: seek: InvalidInput true
// CHECK-NEXT: set_len: InvalidInput true
// CHECK-NEXT: sync_data: InvalidInput true
// CHECK-NEXT: metadata: Other true, 0 bytes
// CHECK-NEXT: set_times: no error
// CHECK-NEXT: open_at: NotADirectory true
// CHECK-NEXT: pipe fs done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "pipe fs done" | %FileCheck %s %}
