// sys::watch as a program written once for every target: the cases that
// need no OS-specific step. Run natively here and as a Windows program by
// lib_watch_wine_run.k. A path is printed with "/" between names.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::poll
import sys::poll::Completion
import sys::time
import sys::watch
import sys::watch::Event
import sys::watch::Scope

fn say(const s: string) {
    try {
        handle::write(handle::stdout(), s.bytes())
        handle::write(handle::stdout(), b"\n")
    } catch e {
    }
}

fn text_of(p: OsStr) -> string {
    var b: [u8]
    for const c in p.bytes() {
        b.push(if c == 0x5C => 0x2F as u8 else => c)
    }

    return string::from_utf8(b) ?? "<bytes>"
}

fn word(e: Event) -> string {
    match e {
        case .Created(const watch, const path, const entry) {
            return f"{watch.value} C {text_of(path)}"
        }
        case .Removed(const watch, const path, const entry) {
            return f"{watch.value} D {text_of(path)}"
        }
        case .Modified(const watch, const path) {
            return f"{watch.value} M {text_of(path)}"
        }
        case .Metadata(const watch, const path) {
            return f"{watch.value} A {text_of(path)}"
        }
        case .Renamed(const watch, const from, const to, const entry) {
            return f"{watch.value} R {text_of(from)}>{text_of(to)}"
        }
        case .Rescan(const watch, const path) {
            return f"{watch.value} S {text_of(path)}"
        }
        case .Stopped(const watch, const error) {
            return f"{watch.value} X"
        }
    }
}

fn pump(@inout p: poll::Poller, @inout w: watch::Watcher, @inout log: [string], ms: u64) panic(NetError!) {
    var got: [Completion] = []
    var b = watch::Batch()
    const end = time::monotonic_ns() + ms * 1000000
    while time::monotonic_ns() < end {
        p.wait(&got, 5000000)
        for const c in got {
            unsafe w.take(&p, c, &b)
            for e in b {
                log.push(word(e))
            }
        }
    }
}

fn shut(@inout p: poll::Poller, @inout w: watch::Watcher) panic(NetError!) -> i32 {
    unsafe w.close(&p)
    var got: [Completion] = []
    var b = watch::Batch()
    var falses: i32 = 0
    for var round: i32 = 0; round < 300 && falses == 0; ++round {
        p.wait(&got, 10000000)
        for const c in got {
            if !unsafe w.take(&p, c, &b) {
                falses += 1
            }
        }
    }

    p.wait(&got, 30000000)
    for const c in got {
        falses += 100
    }

    return falses
}

fn has(const log: [string], const s: string) -> bool {
    for const l in log {
        if l == s {
            return true
        }
    }

    return false
}

// whether any event names `s` (as its path, or one end of a rename)
fn names(const log: [string], const s: string) -> bool {
    for const l in log {
        if l.ends_with(f" {s}") || l.contains(f" {s}>") || l.ends_with(f">{s}") {
            return true
        }
    }

    return false
}

fn dump(const log: [string]) -> string {
    var s = ""
    for const l in log {
        s.push_string(l)
        s.push_string("; ")
    }

    return s
}

static failures: i32 = 0

// Wine (WATCH_UNDER_WINE set) reports nothing in a subdirectory that existed
// before the watch, keeps a renamed subdirectory's old name in later paths,
// and keeps a deleted directory while a handle is open on it: the cases
// that need those are skipped there, and run on Linux and real Windows.
fn wine() -> bool {
    return env::get(OsStr::of("WATCH_UNDER_WINE")) != null
}

fn check_native(n: i32, const name: string, ok: bool, const log: [string]) {
    if wine() {
        say(f"skip {n} {name}: Wine")
        return
    }

    check(n, name, ok, log)
}

// A rename inside one watch: one Renamed, or Removed then Created (both legal).
fn renamed(const log: [string], id: u32, const a: string, const b: string) -> bool {
    return has(log, f"{id} R {a}>{b}") || (has(log, f"{id} D {a}") && has(log, f"{id} C {b}"))
}

fn check(n: i32, const name: string, ok: bool, const log: [string]) {
    if ok {
        say(f"ok {n} {name}")
    } else {
        say(f"FAIL {n} {name}: {dump(log)}")
        failures += 1
    }
}

fn put(const path: string, const s: string) panic(FsError!) {
    var h = fs::open(OsStr::of(path), fs::OpenOptions { write: true, create: true, truncate: true })
    handle::write(h.raw(), s.bytes())
}

fn mkdir(const path: string) panic(FsError!) {
    fs::create_dir(OsStr::of(path), 0o755)
}

fn mv(const a: string, const b: string) panic(FsError!) {
    fs::rename(OsStr::of(a), OsStr::of(b), false)
}

fn rm(const path: string) panic(FsError!) {
    fs::remove_file(OsStr::of(path))
}

fn add(@inout p: poll::Poller, @inout w: watch::Watcher, const path: string, scope: Scope) panic(FsError!) -> u32 {
    return unsafe w.add(&p, OsStr::of(path), scope, watch::What { content: true, metadata: true }).value
}

fn run(@inout p: poll::Poller) panic(NetError!) {
    mkdir("w")
    mkdir("w/sub")
    mkdir("out")
    var w = watch::Watcher()
    unsafe w.open(&p, 3, watch::Limits())
    const tree = add(&p, &w, "w", Scope::Tree)
    const kids = add(&p, &w, "w", Scope::Children)
    const ent  = add(&p, &w, "w/target", Scope::Entry)
    eval if defined!(KAIRO_SYS_TEST) && defined!(_WIN32) {
        say(f"extended records: {w.test_extended()}")
    }

    var log: [string]
    put("w/a", "1")
    pump(&p, &w, &log, 100)
    check(0, "created", has(log, f"{tree} C a") && has(log, f"{kids} C a"), log)
    log.clear()
    put("w/a", "22")
    pump(&p, &w, &log, 100)
    check(0, "modified", has(log, f"{tree} M a"), log)
    log.clear()
    mv("w/a", "w/b")
    pump(&p, &w, &log, 100)
    check(15, "renamed in one directory", renamed(log, tree, "a", "b"), log)
    log.clear()
    put("w/sub/deep", "x")
    pump(&p, &w, &log, 100)
    check_native(5, "tree sees two levels, children does not", has(log, f"{tree} C sub/deep") && !names(log, "deep"), log)
    log.clear()
    mv("w/b", "w/sub/b")
    pump(&p, &w, &log, 100)
    check_native(15, "renamed across directories of a tree", renamed(log, tree, "b", "sub/b"), log)
    log.clear()
    mv("w/sub/b", "out/b")
    pump(&p, &w, &log, 100)
    check_native(16, "renamed out: Removed", has(log, f"{tree} D sub/b"), log)
    log.clear()
    put("out/b2", "b")
    mv("out/b2", "w/c")
    pump(&p, &w, &log, 100)
    check(16, "renamed in: Created", has(log, f"{tree} C c"), log)
    log.clear()
    put("w/d", "d")
    pump(&p, &w, &log, 100)
    log.clear()
    mv("w/d", "w/c")
    pump(&p, &w, &log, 100)
    check(18, "renamed over an existing name", renamed(log, tree, "d", "c"), log)
    log.clear()
    put("w/target", "t")
    pump(&p, &w, &log, 100)
    check(1, "entry appears", has(log, f"{ent} C "), log)
    log.clear()
    put("w/target", "tt")
    pump(&p, &w, &log, 100)
    check(3, "entry rewritten", has(log, f"{ent} M "), log)
    log.clear()
    rm("w/target")
    pump(&p, &w, &log, 100)
    check(1, "entry removed", has(log, f"{ent} D "), log)
    log.clear()
    mkdir("w/dir")
    pump(&p, &w, &log, 100)
    mv("w/dir", "w/dir2")
    pump(&p, &w, &log, 100)
    put("w/dir2/in", "i")
    pump(&p, &w, &log, 100)
    check_native(19, "a renamed directory, events after use the new path", has(log, f"{tree} C dir2/in"), log)
    unsafe w.remove(&p, watch::WatchId { value: kids })
    log.clear()
    put("w/e", "e")
    pump(&p, &w, &log, 100)
    check(37, "no event of a removed watch", has(log, f"{tree} C e") && !has(log, f"{kids} C e"), log)
    unsafe w.remove(&p, watch::WatchId { value: kids })
    unsafe w.remove(&p, watch::WatchId { value: 4242 })
    check(38, "remove of an unknown or dead id", true, log)
    // a long name with `~` in it is no short alias: its removal is Removed
    put("w/my~notes.txt", "x")
    pump(&p, &w, &log, 100)
    log.clear()
    rm("w/my~notes.txt")
    pump(&p, &w, &log, 100)
    check(57, "a long name with ~ removed: Removed", has(log, f"{tree} D my~notes.txt"), log)
    check(39, "close: take false exactly once", shut(&p, &w) == 1, log)
    unsafe w.open(&p, 3, watch::Limits { buffer_bytes: 4096 })
    const small = add(&p, &w, "w", Scope::Tree)
    log.clear()
    for var i: i32 = 0; i < 400; ++i {
        put(f"w/f{i}", "x")
    }

    pump(&p, &w, &log, 300)
    // a buffer smaller than one burst: what does not fit is lost as one
    // Rescan; else every name came
    var every = true
    for var i: i32 = 0; i < 400; ++i {
        every = every && (has(log, f"{small} C f{i}") || has(log, f"{small} M f{i}"))
    }

    check(32, "a burst past the buffer: every name, or a Rescan", has(log, f"{small} S ") || every, log)
    check(40, "close then open again", shut(&p, &w) == 1, log)
    unsafe w.open(&p, 3, watch::Limits())
    mkdir("gone")
    const g = add(&p, &w, "gone", Scope::Children)
    log.clear()
    fs::remove_dir(OsStr::of("gone"))
    pump(&p, &w, &log, 200)
    // W-6 for an Entry watch: its anchor (the entry's directory) renamed away
    mkdir("ea")
    const ea = add(&p, &w, "ea/t", Scope::Entry)
    mv("ea", "eb")
    pump(&p, &w, &log, 200)
    check(43, "an Entry's anchor renamed away: Stopped", has(log, f"{ea} X"), log)
    check_native(43, "anchor removed: Stopped", has(log, f"{g} X"), log)
    check(46, "close: nothing completes after", shut(&p, &w) == 1, log)
    // a watcher with no watch still ends with one take that says false
    unsafe w.open(&p, 3, watch::Limits())
    check(39, "close of a watcher with no watch: take false once", shut(&p, &w) == 1, log)
    eval if defined!(KAIRO_SYS_TEST) && defined!(_WIN32) {
        // a handle whose next read cannot start ends its watch, and every
        // other handle of that watch is given back at once
        mkdir("wf")
        var wf = watch::Watcher()
        unsafe wf.open(&p, 4, watch::Limits())
        const f = add(&p, &wf, "wf", Scope::Tree)
        wf.test_fail_issue(5)
        put("wf/a", "1")
        log.clear()
        pump(&p, &wf, &log, 200)
        check(93, "a read that cannot start: Stopped, handles given back", has(log, f"{f} X") && wf.test_roots() == 0, log)
        check(93, "and close: take false once", shut(&p, &wf) == 1, log)
        // the life read ended in an error: close still ends in one false
        unsafe wf.open(&p, 4, watch::Limits())
        unsafe wf.test_end_life(&p)
        pump(&p, &wf, &log, 50)
        check(94, "close after the life read ended: take false once", shut(&p, &wf) == 1, log)
        // the life read ended and cannot start again: close ends the
        // watcher at once, with no crash, and it opens again
        unsafe wf.open(&p, 4, watch::Limits())
        unsafe wf.test_end_life(&p)
        wf.test_fail_life(2)
        pump(&p, &wf, &log, 50)
        unsafe wf.close(&p)
        unsafe wf.open(&p, 4, watch::Limits())
        check(95, "close with nothing to complete ends the watcher", shut(&p, &wf) == 1, log)
    }
}

fn main() -> i32 {
    try {
        var p = poll::Poller::create()
        run(&p)
    } catch e {
        say("FAIL: raised")
        return 1
    }

    say("done")
    return failures
}

// RUN: rm -rf %t && mkdir -p %t/run
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s -o %t/portable.exe
// RUN: cd %t/run && %t/portable.exe | %FileCheck %s
// REQUIRES: shell, host-linux || host-darwin

// CHECK-NOT: FAIL
// CHECK: done
