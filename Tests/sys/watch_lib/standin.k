// sys::watch's stand-in on UEFI and a legacy BIOS, booted by
// uefi/watch_run.k and legacy_fs/watch_run.k: the program's own changes
// through sys::fs come as exact events, in order, with no delay. A write
// through a handle opened before the watcher is a Modified too. Closing the
// last watcher clears sys::fs's hook.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::poll
import sys::poll::Completion
import sys::standin::clock
import sys::tty
import sys::watch
import sys::watch::Event
import sys::watch::Scope

eval if defined!(__UEFI__) {
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

fn say(const s: string) {
    var line = s.copy()
    line.push_str("\n")
    try {
        tty::write_text(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn text_of(p: OsStr) -> string {
    return to_string(p) ?? "<bytes>"
}

fn mark(t: fs::FileType?) -> string {
    if t == null {
        return ""
    }

    return if t == fs::FileType::Dir => "/" else => "."
}

// one event: C created, D removed, M modified, A metadata, R renamed,
// S rescan, X stopped; a directory ends in "/", a file in "."
fn word(e: Event) -> string {
    match e {
        case .Created(const watch, const path, const entry) {
            return f"{watch.value} C {text_of(path)}{mark(entry)}"
        }
        case .Removed(const watch, const path, const entry) {
            return f"{watch.value} D {text_of(path)}{mark(entry)}"
        }
        case .Modified(const watch, const path) {
            return f"{watch.value} M {text_of(path)}"
        }
        case .Metadata(const watch, const path) {
            return f"{watch.value} A {text_of(path)}"
        }
        case .Renamed(const watch, const from, const to, const entry) {
            return f"{watch.value} R {text_of(from)}>{text_of(to)}{mark(entry)}"
        }
        case .Rescan(const watch, const path) {
            return f"{watch.value} S {text_of(path)}"
        }
        case .Stopped(const watch, const error) {
            return f"{watch.value} X"
        }
    }
}

// every completion for `ms` milliseconds, each event printed
fn pump(@inout p: poll::Poller, @inout w: watch::Watcher, ms: u64) panic(NetError!) -> i32 {
    var got: [Completion] = []
    var b = watch::Batch()
    var falses: i32 = 0
    for var i: u64 = 0; i < ms; ++i {
        p.wait(&got, 1000000)
        for const c in got {
            if !unsafe w.take(&p, c, &b) {
                falses += 1
            }

            for e in b {
                say(word(e))
            }
        }
    }

    return falses
}

fn put(path: string, data: string) panic(FsError!) {
    var h = fs::open(OsStr::of(path), fs::OpenOptions { write: true, create: true })
    handle::write(h.raw(), OsStr::of(data).bytes())
    handle::close(h)
}

fn steps() panic(FsError!, SpawnError!, NetError!) {
    fs::create_dir(OsStr::of("/wt"), 0o777)
    // opened before any watcher: its writes are seen all the same
    var early = fs::open(OsStr::of("/wt/early.txt"), fs::OpenOptions { write: true, create: true })
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 7, watch::Limits())
    say(f"hook set: {watch::test_noting()}")
    const tree = unsafe w.add(&p, OsStr::of("/wt"), Scope::Tree, watch::What { content: true, metadata: true })
    const kids = unsafe w.add(&p, OsStr::of("/wt"), Scope::Children, watch::What())
    const ent  = unsafe w.add(&p, OsStr::of("/wt/e.txt"), Scope::Entry, watch::What())
    say(f"watches {tree.value} {kids.value} {ent.value}")
    fs::create_dir(OsStr::of("/wt/sub"), 0o777)
    put("/wt/sub/new.txt", "new")
    handle::write(early.raw(), OsStr::of("early").bytes())
    fs::rename(OsStr::of("/wt/sub/new.txt"), OsStr::of("/wt/sub/moved.txt"), false)
    put("/wt/e.txt", "e")
    // QEMU's virtual FAT volume, which the UEFI run boots from, cannot
    // write back a renamed directory or a file moved to another directory:
    // the legacy run, on a real FAT image, does both
    eval if !defined!(__UEFI__) {
        fs::rename(OsStr::of("/wt/sub/moved.txt"), OsStr::of("/wt/far.txt"), false)
        fs::rename(OsStr::of("/wt/far.txt"), OsStr::of("/wt/sub/moved.txt"), false)
        fs::rename(OsStr::of("/wt/sub"), OsStr::of("/wt/sub2"), false)
        fs::remove_file(OsStr::of("/wt/sub2/moved.txt"))
    } else {
        fs::remove_file(OsStr::of("/wt/sub/moved.txt"))
    }
    pump(&p, &w, 20)
    say("quiet")
    pump(&p, &w, 20)
    unsafe w.close(&p)
    say(f"close: {pump(&p, &w, 20)} false")
    say(f"hook set: {watch::test_noting()}")
    handle::close(early)
}

fn run() {
    // QEMU's processor does not say how fast its counter runs; the waits
    // here need a clock, not an exact one
    clock::set_counter_hz(1000000000)
    say("watch stand-in:")
    try {
        steps()
    } catch e: NotFound {
        say("NotFound")
    } catch e: AlreadyExists {
        say("AlreadyExists")
    } catch {
        say("failed")
    }

    say("watch stand-in done")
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
