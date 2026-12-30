// sys::watch's stand-in on UEFI and a legacy BIOS, booted by
// uefi/watch_run.k and legacy_fs/watch_run.k: the program's own changes
// through sys::fs come as exact events, in order, with no delay, from any
// thread. A write through a handle opened before the watcher is a
// Modified; a handle to a removed or replaced file names nothing. Queued
// events come before Stopped when the root goes, none after close, and a
// full journal gives Rescan(""). Closing the last watcher stops the
// journaling. A step the tier's file system refuses is printed.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::osthread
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
    line.push_string("\n")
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

fn opened(path: string) panic(FsError!) -> handle::Handle {
    return fs::open(OsStr::of(path), fs::OpenOptions { write: true, create: true })
}

// a write that may fail (its file is gone): what came of it is the events
fn poke(h: handle::RawHandle) {
    try {
        handle::write(h, OsStr::of("x").bytes())
    } catch {
    }
}

// The rules of a tier's file system may refuse a step (UEFI renames no
// directory that holds an open file; the legacy driver replaces or removes
// no open file): the refusal is printed, and its events are the check.
fn mv(a: string, b: string) {
    try {
        fs::rename(OsStr::of(a), OsStr::of(b), false)
    } catch e: PermissionDenied {
        say(f"rename {a}: PermissionDenied")
    } catch e: IoError {
        say(f"rename {a}: IoError {e.kind as u8}")
    } catch {
        say(f"rename {a}: refused")
    }
}

fn rm(a: string) {
    try {
        fs::remove_file(OsStr::of(a))
    } catch e: PermissionDenied {
        say(f"remove {a}: PermissionDenied")
    } catch e: IoError {
        say(f"remove {a}: IoError {e.kind as u8}")
    } catch {
        say(f"remove {a}: refused")
    }
}

fn watcher(@inout p: poll::Poller, @inout w: watch::Watcher, path: string, scope: Scope, limits: watch::Limits) panic(FsError!, SpawnError!) -> u32 {
    unsafe w.open(&p, 7, limits)
    return unsafe w.add(&p, OsStr::of(path), scope, watch::What()).value
}

fn steps() panic(FsError!, SpawnError!, NetError!) {
    fs::create_dir(OsStr::of("/wt"), 0o777)
    // opened before any watcher: its writes are seen all the same
    var early = opened("/wt/early.txt")
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 7, watch::Limits())
    say(f"journaling: {watch::test_noting()}")
    const tree = unsafe w.add(&p, OsStr::of("/wt"), Scope::Tree, watch::What { content: true, metadata: true })
    const kids = unsafe w.add(&p, OsStr::of("/wt"), Scope::Children, watch::What())
    const ent  = unsafe w.add(&p, OsStr::of("/wt/e.txt"), Scope::Entry, watch::What())
    const back = unsafe w.add(&p, OsStr::of("\\wt\\bs.txt"), Scope::Entry, watch::What())
    say(f"watches {tree.value} {kids.value} {ent.value} {back.value}")
    fs::create_dir(OsStr::of("/wt/sub"), 0o777)
    put("/wt/sub/new.txt", "new")
    handle::write(early.raw(), OsStr::of("early").bytes())
    mv("/wt/sub/new.txt", "/wt/sub/moved.txt")
    put("/wt/e.txt", "e")
    put("/wt/bs.txt", "b")
    mv("/wt/sub/moved.txt", "/wt/far.txt")
    mv("/wt/far.txt", "/wt/sub/moved.txt")
    mv("/wt/sub", "/wt/sub2")
    fs::remove_file(OsStr::of("/wt/sub2/moved.txt"))
    pump(&p, &w, 20)
    say("truncate on open:")
    var t = fs::open(OsStr::of("/wt/e.txt"), fs::OpenOptions { write: true, truncate: true })
    handle::close(t)
    pump(&p, &w, 20)
    say("a handle under a renamed directory:")
    var inner = opened("/wt/sub2/h.txt")
    mv("/wt/sub2", "/wt/sub3")
    poke(inner.raw())
    handle::close(inner)
    pump(&p, &w, 20)
    say("rename onto an existing name:")
    var hx = opened("/wt/x.txt")
    var hy = opened("/wt/y.txt")
    pump(&p, &w, 20)
    say("-")
    mv("/wt/x.txt", "/wt/y.txt")
    poke(hy.raw())
    poke(hx.raw())
    handle::close(hy)
    handle::close(hx)
    pump(&p, &w, 20)
    say("a removed file's handle:")
    var hz = opened("/wt/z.txt")
    rm("/wt/z.txt")
    poke(hz.raw())
    handle::close(hz)
    pump(&p, &w, 20)
    say("quiet")
    pump(&p, &w, 20)
    unsafe w.close(&p)
    say(f"close: {pump(&p, &w, 20)} false")
    say(f"journaling: {watch::test_noting()}")
    handle::close(early)

    // queued events, then the root removed: they come, then Stopped
    say("root removed:")
    fs::create_dir(OsStr::of("/wr"), 0o777)
    put("/wr/f", "f")
    var wr = watch::Watcher()
    watcher(&p, &wr, "/wr", Scope::Tree, watch::Limits())
    fs::remove_file(OsStr::of("/wr/f"))
    fs::remove_dir(OsStr::of("/wr"))
    put("/wt/after.txt", "a")
    pump(&p, &wr, 20)
    unsafe wr.close(&p)
    pump(&p, &wr, 20)
    say("root renamed:")
    fs::create_dir(OsStr::of("/wq"), 0o777)
    var wq = watch::Watcher()
    watcher(&p, &wq, "/wq", Scope::Tree, watch::Limits())
    put("/wq/g", "g")
    mv("/wq", "/wq2")
    put("/wt/h.txt", "h")
    pump(&p, &wq, 20)
    unsafe wq.close(&p)
    pump(&p, &wq, 20)

    // close with events queued: none is delivered, one take says false
    say("close with queued events:")
    var wc = watch::Watcher()
    watcher(&p, &wc, "/wt", Scope::Tree, watch::Limits())
    put("/wt/c.txt", "c")
    unsafe wc.close(&p)
    say(f"close: {pump(&p, &wc, 20)} false")

    // more than the journal holds: Rescan("") after what fit
    say("full journal:")
    var wf = watch::Watcher()
    const fid = watcher(&p, &wf, "/wt", Scope::Tree, watch::Limits { buffer_bytes: 4096 })
    fs::create_dir(OsStr::of("/wt/many"), 0o777)
    for var i: i32 = 0; i < 300; ++i {
        put(f"/wt/many/file{i}", "m")
    }

    var got: [Completion] = []
    var b = watch::Batch()
    var created = 0
    var rescans = 0
    var last = ""
    for var round: i32 = 0; round < 20; ++round {
        p.wait(&got, 1000000)
        for const c in got {
            unsafe wf.take(&p, c, &b)
            for e in b {
                last = word(e)
                if last == f"{fid} S " {
                    rescans += 1
                } else {
                    created += 1
                }
            }
        }
    }

    say(f"full: some {created > 0 && created < 300}, rescan {rescans}, last {last}")
    unsafe wf.close(&p)
    pump(&p, &wf, 20)
    threads(&p)
}

// Two threads open, write, close and remove 2000 files each while this
// one takes and adds and removes a second watch: every file each thread
// made comes, in the order its thread made them, and when all is closed no
// handle is left in the path map. Without the stand-in's lock the threads'
// changes and the takes corrupt the journal and the map.
priv eval FILES: i32 = 2000
static was_opened: [[u8; 2000]; 3]
static seen_n: [u32; 3] // Created events the taker counted, per thread
static ended: u32 = 0

// The legacy FAT driver keeps no lock of its own across threads (its stat,
// open and remove race), so there the makers and the add take turns at the
// driver; the hook still runs beside the taker. UEFI's firmware calls are one at a time
// already, and the makers run at once.
static fat_turn: u32 = 0

fn turn_take() {
    eval if !defined!(__UEFI__) {
        var free: u32 = 0
        while !__builtin_atomic_cas(&fat_turn, &free, 1, false, MemoryOrder::Acquire, MemoryOrder::Relaxed) {
            free = 0
            osthread::yield_now()
        }
    }
}

fn turn_give() {
    eval if !defined!(__UEFI__) {
        __builtin_atomic_store(&fat_turn, 0, MemoryOrder::Release)
    }
}

fn maker(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    var made_n: u32 = 0
    for var i: i32 = 0; i < FILES; ++i {
        // the taker keeps up: at most 100 files ahead of it, so the journal
        // never fills: C, M and D of a file, in two watches, are 138 bytes,
        // and both threads at the limit hold about 28 KiB of the 64
        while made_n > __builtin_atomic_load(&seen_n[k], MemoryOrder::Acquire) + 100 {
            osthread::yield_now()
        }

        const name = f"/wh/t{k}_{i}"
        turn_take()
        try {
            var h = opened_file(name)
            was_opened[k][i as usize] = 1
            made_n += 1
            handle::write(h.raw(), OsStr::of("x").bytes())
            handle::close(h)
            fs::remove_file(OsStr::of(name))
        } catch {
        }

        turn_give()
    }

    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Release)
}

fn opened_file(const path: string) panic(FsError!) -> handle::Handle {
    return fs::open(OsStr::of(path), fs::OpenOptions { write: true, create: true })
}

// the index after "t{k}_" in a Created word of watch `id`, or -1
fn index_of(const s: string, id: u32, k: usize) -> i32 {
    const head = f"{id} C t{k}_"
    if !s.starts_with(head) || !s.ends_with(".") {
        return -1
    }

    var v: i32 = 0
    const b = s.bytes()
    for var i: usize = head.size(); i + 1 < b.size(); ++i {
        v = v * 10 + (b[i] - 0x30) as i32
    }

    return v
}

fn threads(@inout p: poll::Poller) panic(FsError!, SpawnError!, NetError!) {
    say("threads:")
    fs::create_dir(OsStr::of("/wh"), 0o777)
    var w = watch::Watcher()
    const id = watcher(&p, &w, "/wh", Scope::Children, watch::Limits { buffer_bytes: 65536 })
    var a = unsafe osthread::create(maker, unsafe (1 as usize as unsafe *void), osthread::Options {})
    var c = unsafe osthread::create(maker, unsafe (2 as usize as unsafe *void), osthread::Options {})
    var last: [i32; 3]
    var count: [i32; 3]
    last[1] = -1
    last[2] = -1
    var good = true
    var lost = false
    var got: [Completion] = []
    var b = watch::Batch()
    var quiet = 0
    var round = 0
    var churn: u32 = 0
    var churns_refused = 0
    // until both threads ended and nothing came for a while after
    while quiet < 200 || __builtin_atomic_load(&ended, MemoryOrder::Acquire) < 2 {
        p.wait(&got, 1000000)
        quiet += 1
        round += 1
        // a second watch comes and goes while the threads work
        if round % 7 == 0 {
            if churn == 0 {
                // the legacy FAT driver can refuse a step taken beside the
                // threads' own: a refused add is tried again later
                turn_take()
                try {
                    churn = unsafe w.add(&p, OsStr::of("/wh"), Scope::Tree, watch::What()).value
                } catch e {
                    churns_refused += 1
                }

                turn_give()
            } else {
                unsafe w.remove(&p, watch::WatchId { value: churn })
                churn = 0
            }
        }

        for const cc in got {
            unsafe w.take(&p, cc, &b)
            for e in b {
                quiet = 0
                const s = word(e)
                lost = lost || s == f"{id} S "
                for var k: usize = 1; k < 3; ++k {
                    const i = index_of(s, id, k)
                    if i >= 0 {
                        good = good && i > last[k]
                        last[k] = i
                        count[k] += 1
                        __builtin_atomic_store(&seen_n[k], count[k] as u32, MemoryOrder::Release)
                    }
                }
            }
        }

        osthread::yield_now()
    }

    osthread::join(a)
    osthread::join(c)
    // each thread alone writes its flags, and join orders them before this read
    var all = true
    for var k: usize = 1; k < 3; ++k {
        var n = 0
        for var i: usize = 0; i < 2000; ++i {
            if was_opened[k][i] != 0 {
                n += 1
            }
        }

        all = all && n == count[k] && n > 0
        if n != count[k] || n == 0 {
            say(f"thread {k}: made {n}, came {count[k]}")
        }
    }

    if churn != 0 {
        unsafe w.remove(&p, watch::WatchId { value: churn })
    }

    say(f"threads: every made file came {all}, in order {good}, lost {lost}")
    say(f"threads: tracked handles left {watch::test_tracked()}")
    unsafe w.close(&p)
    pump(&p, &w, 20)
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
