// sys::watch on Linux, once on io_uring and once on epoll: each case of the
// design's checklist that runs on one machine with one writer prints "ok"
// with its number, or "FAIL" with the events it saw. Paths are relative to
// the test's directory.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::osthread
import sys::poll
import sys::poll::Completion
import sys::time
import sys::watch
import sys::watch::Event
import sys::watch::Scope

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
    import os::posix::misc as posix_misc
}

fn say(const s: string) {
    try {
        handle::write(handle::stdout(), s.bytes())
        handle::write(handle::stdout(), b"\n")
    } catch e {
    }
}

fn text_of(p: OsStr) -> string {
    return to_string(p) ?? "<bytes>"
}

fn mark(t: fs::FileType?) -> string {
    if t == null {
        return ""
    }

    if t == fs::FileType::Dir {
        return "/"
    }

    if t == fs::FileType::File {
        return "."
    }

    return "~"
}

// One event as a word: C created, D removed, M modified, A metadata,
// R renamed, S rescan, X stopped; a directory ends in "/".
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
            return f"{watch.value} X {error.kind as u8}"
        }
    }
}

// Takes completions for `ms` milliseconds, logging every event.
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

// Closes `w`: takes completions until `take` says false; how many falses.
fn shut(@inout p: poll::Poller, @inout w: watch::Watcher) panic(NetError!) -> i32 {
    unsafe w.close(&p)
    var got: [Completion] = []
    var b = watch::Batch()
    var falses: i32 = 0
    for var round: i32 = 0; round < 200 && falses == 0; ++round {
        p.wait(&got, 10000000)
        for const c in got {
            if !unsafe w.take(&p, c, &b) {
                falses += 1
            }
        }
    }

    // nothing is left to come after the false
    p.wait(&got, 20000000)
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

fn at(const log: [string], const s: string) -> usize {
    for var i: usize = 0; i < log.size(); ++i {
        if log[i] == s {
            return i
        }
    }

    return 1000000
}

// The last event whose text ends in " <path>" (any kind), or "".
fn last_about(const log: [string], const path: string) -> string {
    var r = ""
    for const l in log {
        if l.ends_with(f" {path}") || l.ends_with(f" {path}/") || l.ends_with(f" {path}.") {
            r = l.copy()
        }
    }

    return r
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
static racing: u32 = 1

// 10: changes racing with add
fn churn(arg: unsafe *void) {
    var i: i32 = 0
    while __builtin_atomic_load(const &racing, MemoryOrder::Relaxed) != 0 {
        try {
            mkdir(f"tr/d{i % 7}")
            touch(f"tr/d{i % 7}/f")
            rm(f"tr/d{i % 7}/f")
            rmdir(f"tr/d{i % 7}")
        } catch e {
        }

        i += 1
    }
}

fn check(n: i32, const name: string, ok: bool, const log: [string]) {
    if ok {
        say(f"ok {n} {name}")
    } else {
        say(f"FAIL {n} {name}: {dump(log)}")
        failures += 1
    }
}

fn touch(const path: string) panic(FsError!) {
    var h = fs::open(OsStr::of(path), fs::OpenOptions { write: true, create: true })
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

fn rmdir(const path: string) panic(FsError!) {
    fs::remove_dir(OsStr::of(path))
}

fn rm_tree(const path: string) {
    try {
        var names: [string]
        var dirs:  [bool]
        var r = fs::DirReader::open(OsStr::of(path))
        for e in r {
            names.push(text_of(e.name))
            dirs.push(e.file_type == fs::FileType::Dir)
        }

        for var i: usize = 0; i < names.size(); ++i {
            if dirs[i] {
                rm_tree(f"{path}/{names[i]}")
            } else {
                rm(f"{path}/{names[i]}")
            }
        }

        rmdir(path)
    } catch e {
    }
}

fn fresh(const path: string) panic(FsError!) {
    rm_tree(path)
    mkdir(path)
}

fn open_watcher(@inout p: poll::Poller, @inout w: watch::Watcher, limits: watch::Limits) panic(SpawnError!) {
    unsafe w.open(&p, 7, limits)
}

fn add(@inout p: poll::Poller, @inout w: watch::Watcher, const path: string, scope: Scope, what: watch::What) panic(FsError!) -> u32 {
    return unsafe w.add(&p, OsStr::of(path), scope, what).value
}

fn all() -> watch::What {
    return watch::What { content: true, metadata: true }
}

// --- the cases ---

fn basics(@inout p: poll::Poller) panic(NetError!) {
    fresh("t1")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "t1", Scope::Tree, all())
    var log: [string]
    put("t1/a", "x")
    pump(&p, &w, &log, 30)
    check(0, "created and modified", has(log, f"{id} C a") && has(log, f"{id} M a"), log)
    log.clear()
    mv("t1/a", "t1/b")
    pump(&p, &w, &log, 30)
    check(15, "rename in one directory is one event", has(log, f"{id} R a>b") && !has(log, f"{id} D a"), log)
    mkdir("t1/d")
    pump(&p, &w, &log, 30)
    log.clear()
    mv("t1/b", "t1/d/b")
    pump(&p, &w, &log, 30)
    check(15, "rename across two directories of a tree", has(log, f"{id} R b>d/b"), log)
    log.clear()
    fs::set_mode(OsStr::of("t1/d/b"), 0o600)
    rm("t1/d/b")
    pump(&p, &w, &log, 30)
    check(6, "metadata and removal", has(log, f"{id} A d/b") && has(log, f"{id} D d/b"), log)
    // 14: several completions in one wait, each take clears the batch
    log.clear()
    for var i: i32 = 0; i < 50; ++i {
        touch(f"t1/m{i}")
    }

    var got: [Completion] = []
    var b = watch::Batch()
    var many = true
    var seen: usize = 0
    for var round: i32 = 0; round < 20; ++round {
        p.wait(&got, 5000000)
        for const c in got {
            unsafe w.take(&p, c, &b)
            for e in b {
                seen += 1
            }

            many = many && b.count() <= 200
        }
    }

    check(14, "every take fills a cleared batch", many && seen >= 50, log)
    check(39, "close: take false exactly once, then nothing", shut(&p, &w) == 1, log)
    // 40: the same object again
    open_watcher(&p, &w, watch::Limits())
    const id2 = add(&p, &w, "t1", Scope::Children, all())
    log.clear()
    touch("t1/again")
    pump(&p, &w, &log, 30)
    check(40, "close then open again", has(log, f"{id2} C again"), log)
    shut(&p, &w)
}

fn scopes(@inout p: poll::Poller) panic(NetError!) {
    fresh("t2")
    mkdir("t2/sub")
    mkdir("t2/sub/deep")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const kid = add(&p, &w, "t2", Scope::Children, all())
    const ent = add(&p, &w, "t2/later", Scope::Entry, all())
    const dir = add(&p, &w, "t2/sub", Scope::Entry, all())
    var log: [string]
    touch("t2/sub/deep/f")
    touch("t2/sub/g")
    pump(&p, &w, &log, 30)
    check(5, "children: two levels down is not reported", !has(log, f"{kid} C sub/deep/f") && !has(log, f"{kid} C deep/f"), log)
    check(4, "entry on a directory: none for its children", last_about(log, "g") == "", log)
    log.clear()
    put("t2/later", "one")
    pump(&p, &w, &log, 30)
    check(1, "entry on a name that did not exist", has(log, f"{ent} C .") || has(log, f"{ent} C ") , log)
    log.clear()
    // an editor's save: a new file renamed over the name
    put("t2/later.tmp", "two")
    mv("t2/later.tmp", "t2/later")
    pump(&p, &w, &log, 30)
    log.clear()
    put("t2/later", "three")
    pump(&p, &w, &log, 30)
    check(2, "entry replaced by rename: events go on", has(log, f"{ent} M "), log)
    log.clear()
    // truncated and rewritten in place
    var h = fs::open(OsStr::of("t2/later"), fs::OpenOptions { write: true, truncate: true })
    handle::write(h.raw(), b"4")
    pump(&p, &w, &log, 30)
    check(3, "entry truncated and rewritten", has(log, f"{ent} M "), log)
    log.clear()
    fs::set_mode(OsStr::of("t2/sub"), 0o700)
    pump(&p, &w, &log, 30)
    check(4, "entry on a directory: its own events", has(log, f"{dir} A "), log)
    shut(&p, &w)
}

fn add_errors(@inout p: poll::Poller) panic(NetError!) {
    fresh("t3")
    touch("t3/file")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    var missing = false
    try {
        add(&p, &w, "t3/none", Scope::Tree, all())
    } catch e: NotFound {
        missing = true
    }

    var notdir = false
    try {
        add(&p, &w, "t3/file", Scope::Children, all())
    } catch e: IoError {
        notdir = e.kind == ErrorKind::NotADirectory
    }

    var empty: [string]
    check(6, "add: NotFound and NotADirectory", missing && notdir, empty)
    var noname = false
    try {
        add(&p, &w, "t3/..", Scope::Entry, all())
    } catch e: IoError {
        noname = e.kind == ErrorKind::InvalidInput
    }

    check(6, "add: an entry with no name", noname, empty)
    // 7: the anchor through a link is resolved once
    fs::symlink(OsStr::of("real"), OsStr::of("t3/link"), true)
    mkdir("t3/real")
    mkdir("t3/other")
    const id = add(&p, &w, "t3/link", Scope::Children, all())
    rm("t3/link")
    fs::symlink(OsStr::of("other"), OsStr::of("t3/link"), true)
    var log: [string]
    touch("t3/real/a")
    touch("t3/other/b")
    pump(&p, &w, &log, 30)
    check(7, "anchor link resolved once", has(log, f"{id} C a") && last_about(log, "b") == "", log)
    // 8: a link to a directory inside a tree is an entry, never entered
    const tr = add(&p, &w, "t3", Scope::Tree, all())
    log.clear()
    fs::symlink(OsStr::of("real"), OsStr::of("t3/l2"), true)
    pump(&p, &w, &log, 30)
    touch("t3/real/c")
    pump(&p, &w, &log, 30)
    check(8, "a link in a tree is an entry", has(log, f"{tr} C l2") && !has(log, f"{tr} C l2/c") && has(log, f"{tr} C real/c"), log)
    shut(&p, &w)
}

fn overlap(@inout p: poll::Poller) panic(NetError!) {
    fresh("t4")
    mkdir("t4/in")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const a = add(&p, &w, "t4", Scope::Tree, all())
    const b = add(&p, &w, "t4", Scope::Children, all())
    const c = add(&p, &w, "t4/in", Scope::Tree, all())
    var log: [string]
    touch("t4/x")
    touch("t4/in/y")
    pump(&p, &w, &log, 30)
    check(9, "overlapping watches each report", has(log, f"{a} C x") && has(log, f"{b} C x") && has(log, f"{a} C in/y") && has(log, f"{c} C y"), log)
    unsafe w.remove(&p, watch::WatchId { value: c })
    log.clear()
    touch("t4/in/z")
    pump(&p, &w, &log, 30)
    check(9, "removing one leaves the other whole", has(log, f"{a} C in/z") && !has(log, f"{c} C z"), log)
    check(37, "no event of a removed watch", !has(log, f"{c} C z"), log)
    unsafe w.remove(&p, watch::WatchId { value: c })
    unsafe w.remove(&p, watch::WatchId { value: 999 })
    touch("t4/after")
    pump(&p, &w, &log, 30)
    check(38, "remove of an unknown or dead id", has(log, f"{a} C after"), log)
    shut(&p, &w)
}

fn coalescing(@inout p: poll::Poller) panic(NetError!) {
    fresh("t5")
    touch("t5/f")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "t5", Scope::Tree, all())
    var log: [string]
    var h = fs::open(OsStr::of("t5/f"), fs::OpenOptions { write: true })
    for var i: i32 = 0; i < 10000; ++i {
        handle::write(h.raw(), b"x")
    }

    pump(&p, &w, &log, 50)
    check(11, "10000 writes: at least one Modified", has(log, f"{id} M f"), log)
    log.clear()
    touch("t5/brief")
    rm("t5/brief")
    pump(&p, &w, &log, 30)
    const last = last_about(log, "brief")
    check(12, "made and removed: never Created last", last != f"{id} C brief", log)
    // 13: a directory's Created comes before any event inside it
    log.clear()
    mkdir("t5/d")
    touch("t5/d/in")
    pump(&p, &w, &log, 40)
    const c = at(log, f"{id} C d/")
    var order = c != 1000000
    for var i: usize = 0; i < c && i < log.size(); ++i {
        if log[i].starts_with(f"{id} C d/in") {
            order = false
        }
    }

    check(13, "a directory's Created first", order, log)
    shut(&p, &w)
}

fn renames(@inout p: poll::Poller) panic(NetError!) {
    fresh("t6")
    mkdir("t6/w1")
    mkdir("t6/w2")
    mkdir("t6/out")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const one = add(&p, &w, "t6/w1", Scope::Tree, all())
    const two = add(&p, &w, "t6/w2", Scope::Tree, all())
    touch("t6/w1/f")
    touch("t6/out/g")
    var log: [string]
    pump(&p, &w, &log, 20)
    log.clear()
    mv("t6/w1/f", "t6/out/f")
    pump(&p, &w, &log, 40)
    check(16, "renamed out: Removed", has(log, f"{one} D f"), log)
    log.clear()
    mv("t6/out/g", "t6/w1/g")
    pump(&p, &w, &log, 30)
    check(16, "renamed in: Created", has(log, f"{one} C g"), log)
    log.clear()
    mv("t6/w1/g", "t6/w2/g")
    pump(&p, &w, &log, 30)
    check(17, "between two watches", has(log, f"{one} D g") && has(log, f"{two} C g"), log)
    log.clear()
    touch("t6/w2/h")
    pump(&p, &w, &log, 20)
    log.clear()
    mv("t6/w2/h", "t6/w2/g")
    pump(&p, &w, &log, 30)
    check(18, "rename over an existing name", has(log, f"{two} R h>g"), log)
    // 19: a directory renamed inside a tree, then events use the new path
    mkdir("t6/w1/dd")
    touch("t6/w1/dd/x")
    pump(&p, &w, &log, 30)
    log.clear()
    mv("t6/w1/dd", "t6/w1/ee")
    pump(&p, &w, &log, 30)
    touch("t6/w1/ee/y")
    pump(&p, &w, &log, 30)
    check(19, "a renamed directory: one event, new paths after", has(log, f"{one} R dd>ee/") && has(log, f"{one} C ee/y") && last_about(log, "dd/x") == "", log)
    // 20: renamed out, then a change inside it: nothing
    log.clear()
    mv("t6/w1/ee", "t6/out/ee")
    pump(&p, &w, &log, 40)
    touch("t6/out/ee/z")
    pump(&p, &w, &log, 30)
    check(20, "renamed out then changed: nothing", has(log, f"{one} D ee/") && last_about(log, "ee/z") == "", log)
    // 21: renamed in with content, then changes inside are reported
    log.clear()
    mkdir("t6/out/big")
    mkdir("t6/out/big/sub")
    touch("t6/out/big/sub/a")
    mv("t6/out/big", "t6/w1/big")
    pump(&p, &w, &log, 40)
    touch("t6/w1/big/sub/b")
    pump(&p, &w, &log, 30)
    check(21, "renamed in with content: Created, then events inside", has(log, f"{one} C big/") && has(log, f"{one} C big/sub/b"), log)
    // 22: nine halves with no partner: all go out alone, within the window
    log.clear()
    for var i: i32 = 0; i < 9; ++i {
        touch(f"t6/w2/n{i}")
    }

    pump(&p, &w, &log, 20)
    log.clear()
    for var i: i32 = 0; i < 9; ++i {
        mv(f"t6/w2/n{i}", f"t6/out/n{i}")
    }

    pump(&p, &w, &log, 50)
    var nine = true
    for var i: i32 = 0; i < 9; ++i {
        nine = nine && has(log, f"{two} D n{i}")
    }

    check(22, "nine unmatched halves", nine, log)
    shut(&p, &w)
}

fn new_dirs(@inout p: poll::Poller) panic(NetError!) {
    fresh("t7")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "t7", Scope::Tree, all())
    var log: [string]
    // 26: mkdir -p a/b/c and a file in c at once; after Created(a) the
    // whole of a is covered: a file written in c then has its event
    var good = true
    for var i: i32 = 0; i < 1000 && good; ++i {
        log.clear()
        mkdir(f"t7/a{i}")
        mkdir(f"t7/a{i}/b")
        mkdir(f"t7/a{i}/b/c")
        touch(f"t7/a{i}/b/c/f")
        var tries = 0
        while !has(log, f"{id} C a{i}/") && tries < 200 {
            pump(&p, &w, &log, 1)
            tries += 1
        }

        touch(f"t7/a{i}/b/c/g")
        tries = 0
        while !has(log, f"{id} C a{i}/b/c/g") && tries < 200 {
            pump(&p, &w, &log, 1)
            tries += 1
        }

        good = has(log, f"{id} C a{i}/") && has(log, f"{id} C a{i}/b/c/g") && fs::exists(OsStr::of(f"t7/a{i}/b/c/f"))
        for const l in log {
            if l.starts_with(f"{id} C a{i}/b") {
                // nothing inside a comes before a's Created
                good = good && at(log, l) > at(log, f"{id} C a{i}/")
            }
        }
    }

    check(26, "cover before deliver, 1000 times", good, log)
    // 27: made and removed before it is covered
    const before = w.test_nodes()
    for var i: i32 = 0; i < 50; ++i {
        mkdir(f"t7/q{i}")
        rmdir(f"t7/q{i}")
    }

    log.clear()
    pump(&p, &w, &log, 50)
    check(27, "made and removed before cover: no leak", w.test_nodes() == before, log)
    // 29, 30: a directory replaced by a file, or by a link out of the tree
    fresh("t7out")
    for var i: i32 = 0; i < 50; ++i {
        mkdir(f"t7/r{i}")
        rmdir(f"t7/r{i}")
        if i % 2 == 0 {
            touch(f"t7/r{i}")
        } else {
            fs::symlink(OsStr::of("../t7out"), OsStr::of(f"t7/r{i}"), true)
        }
    }

    pump(&p, &w, &log, 50)
    log.clear()
    touch("t7out/outside")
    pump(&p, &w, &log, 30)
    check(29, "a directory replaced by a file or a link", w.test_nodes() == before, log)
    check(30, "no watch lands outside", last_about(log, "outside") == "" && w.test_nodes() == before, log)
    // 28: a big tree renamed in: each take covers at most the budget
    fresh("t7big")
    for var i: i32 = 0; i < 40; ++i {
        mkdir(f"t7big/d{i}")
        for var j: i32 = 0; j < 25; ++j {
            mkdir(f"t7big/d{i}/e{j}")
        }
    }

    log.clear()
    mv("t7big", "t7/big")
    var max_walk: usize = 0
    var got: [Completion] = []
    var b = watch::Batch()
    var created = false
    for var round: i32 = 0; round < 400 && !created; ++round {
        p.wait(&got, 5000000)
        for const c in got {
            unsafe w.take(&p, c, &b)
            if w.test_walked() > max_walk {
                max_walk = w.test_walked()
            }

            for e in b {
                var s = word(e)
                created = created || s == f"{id} C big/"
                log.push(s)
            }
        }

        touch("t7/other")
    }

    check(28, "a 1000-directory tree: the walk is bounded", created && max_walk <= 64 && w.test_nodes() >= before + 1000, log)
    shut(&p, &w)
}

fn overflow(@inout p: poll::Poller) panic(NetError!) {
    fresh("t8")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "t8", Scope::Tree, all())
    const ch = add(&p, &w, "t8", Scope::Children, all())
    // more records than the queue holds before the first take, and a
    // directory made in the gap
    var q: i32 = 16384
    try {
        var h = fs::open(OsStr::of("/proc/sys/fs/inotify/max_queued_events"), fs::OpenOptions { read: true })
        var buf: [u8; 32]
        var v: [u8;] = buf[0..32]
        const n = handle::read(h.raw(), &v)
        q = 0
        for var i: usize = 0; i < n && buf[i] >= 0x30 && buf[i] <= 0x39; ++i {
            q = q * 10 + (buf[i] - 0x30) as i32
        }
    } catch e {
    }

    for var i: i32 = 0; i < q + 1000; ++i {
        touch(f"t8/f{i}")
    }

    mkdir("t8/gap")
    var log: [string]
    pump(&p, &w, &log, 300)
    touch("t8/gap/after")
    pump(&p, &w, &log, 40)
    check(31, "overflow: Rescan, then a directory made in the gap is covered", has(log, f"{id} S ") && has(log, f"{ch} S ") && has(log, f"{id} C gap/after"), log)
    // 33: overflow twice, and while a walk runs, by records fed to the parser
    log.clear()
    var rec: [u8]
    overflow_record(&rec)
    overflow_record(&rec)
    var b = watch::Batch()
    w.test_feed(rec, &b)
    for e in b {
        log.push(word(e))
    }

    pump(&p, &w, &log, 100)
    var rescans: i32 = 0
    for const l in log {
        if l == f"{id} S " {
            rescans += 1
        }
    }

    check(33, "overflow twice: one Rescan when the walk ends", rescans >= 1 && rescans <= 2, log)
    shut(&p, &w)
}

fn overflow_record(@inout rec: [u8]) {
    put_u32(&rec, 0xFFFFFFFF)
    put_u32(&rec, 0x4000)
    put_u32(&rec, 0)
    put_u32(&rec, 0)
}

fn put_u32(@inout rec: [u8], v: u32) {
    rec.push((v & 0xFF) as u8)
    rec.push(((v >> 8) & 0xFF) as u8)
    rec.push(((v >> 16) & 0xFF) as u8)
    rec.push(((v >> 24) & 0xFF) as u8)
}

fn record(@inout rec: [u8], wd: i32, mask: u32, cookie: u32, const name: string) {
    put_u32(&rec, wd as u32)
    put_u32(&rec, mask)
    put_u32(&rec, cookie)
    var len = name.size() + 1
    len = (len + 15) / 16 * 16
    if name.size() == 0 {
        len = 0
    }

    put_u32(&rec, len as u32)
    const b = name.bytes()
    for var i: usize = 0; i < len; ++i {
        rec.push(if i < b.size() => b[i] else => 0)
    }
}

fn parser(@inout p: poll::Poller) panic(NetError!) {
    fresh("t9")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "t9", Scope::Children, all())
    const wd = w.test_wd(watch::WatchId { value: id })
    var rec: [u8]
    var log: [string]
    var b = watch::Batch()
    // a descriptor sys never added: dropped
    record(&rec, wd + 1000, 0x100, 0, "ghost")
    // the halves of a rename 5 ms apart: paired
    record(&rec, wd, 0x40, 77, "p")
    w.test_feed(rec, &b)
    for e in b {
        log.push(word(e))
    }

    time::sleep_ns(5000000)
    rec.clear()
    record(&rec, wd, 0x80, 77, "q")
    w.test_feed(rec, &b)
    for e in b {
        log.push(word(e))
    }

    check(54, "a record of an unknown descriptor is dropped", last_about(log, "ghost") == "", log)
    check(23, "halves 5 ms apart: paired", has(log, f"{id} R p>q"), log)
    // W3: f renamed away (its half held), then g renamed onto f: f's
    // Removed comes before the rename that names f last
    log.clear()
    rec.clear()
    record(&rec, wd, 0x40, 81, "f")
    record(&rec, wd, 0x40, 82, "g")
    record(&rec, wd, 0x80, 82, "f")
    w.test_feed(rec, &b)
    for e in b {
        log.push(word(e))
    }

    pump(&p, &w, &log, 30)
    check(93, "a held half goes before a newer event about its name", at(log, f"{id} D f") < at(log, f"{id} R g>f"), log)
    log.clear()
    rec.clear()
    record(&rec, wd, 0x40, 78, "r")
    w.test_feed(rec, &b)
    time::sleep_ns(20000000)
    rec.clear()
    record(&rec, wd, 0x80, 78, "s")
    w.test_feed(rec, &b)
    for e in b {
        log.push(word(e))
    }

    pump(&p, &w, &log, 30)
    check(23, "halves 20 ms apart: Removed then Created", has(log, f"{id} D r") && has(log, f"{id} C s") && at(log, f"{id} D r") < at(log, f"{id} C s"), log)
    // the ambiguous state: a reissued descriptor answers with Rescan until
    // the old watch's IN_IGNORED is read
    log.clear()
    w.test_ambiguous(wd)
    rec.clear()
    record(&rec, wd, 0x100, 0, "amb")
    record(&rec, wd, 0x8000, 0, "")
    record(&rec, wd, 0x100, 0, "clear")
    w.test_feed(rec, &b)
    for e in b {
        log.push(word(e))
    }

    check(54, "reissued descriptor: Rescan until IN_IGNORED", has(log, f"{id} S ") && !has(log, f"{id} C amb") && has(log, f"{id} C clear"), log)
    shut(&p, &w)
    // 55: an IN_IGNORED for a directory sys did not remove (deleted)
    fresh("t9b")
    mkdir("t9b/sub")
    open_watcher(&p, &w, watch::Limits())
    const tr = add(&p, &w, "t9b", Scope::Tree, all())
    const n0 = w.test_nodes()
    log.clear()
    rmdir("t9b/sub")
    pump(&p, &w, &log, 30)
    const n = w.test_nodes()
    touch("t9b/later")
    pump(&p, &w, &log, 30)
    check(55, "IN_IGNORED of a deleted directory: node dropped", n == n0 - 1 && has(log, f"{tr} D sub/") && has(log, f"{tr} C later"), log)
    shut(&p, &w)
}

fn lifetime(@inout p: poll::Poller) panic(NetError!) {
    fresh("ta")
    mkdir("ta/root")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "ta/root", Scope::Tree, all())
    var log: [string]
    rmdir("ta/root")
    pump(&p, &w, &log, 30)
    mkdir("ta/root")
    touch("ta/root/x")
    pump(&p, &w, &log, 30)
    var x = 0
    for const l in log {
        if l.starts_with(f"{id} X") {
            x += 1
        }
    }

    check(43, "anchor removed: Stopped once, then silence", x == 1 && log[log.size() - 1].starts_with(f"{id} X"), log)
    check(44, "made again under the name: no re-attach", !has(log, f"{id} C x"), log)
    // renamed
    fresh("tb")
    mkdir("tb/root")
    const r2 = add(&p, &w, "tb/root", Scope::Children, all())
    log.clear()
    mv("tb/root", "tb/moved")
    pump(&p, &w, &log, 30)
    check(43, "anchor renamed: Stopped", has(log, f"{r2} X 23"), log)
    // 45: a parent of the root renamed: covered directories go on, the first new
    // directory the old path cannot reach ends the watch with Stopped(NotFound)
    fresh("tc")
    mkdir("tc/p")
    mkdir("tc/p/root")
    mkdir("tc/p/tree")
    const r3 = add(&p, &w, "tc/p/root", Scope::Children, all())
    const t3 = add(&p, &w, "tc/p/tree", Scope::Tree, all())
    mv("tc/p", "tc/q")
    log.clear()
    touch("tc/q/root/y")
    mkdir("tc/q/tree/new")
    pump(&p, &w, &log, 30)
    touch("tc/q/tree/new/f")
    pump(&p, &w, &log, 30)
    check(45, "a parent of the anchor renamed: Stopped(NotFound) at the first new directory", has(log, f"{r3} C y") && has(log, f"{t3} X 23") && !has(log, f"{t3} C new/f"), log)
    // 41: close with a walk pending and a held half
    fresh("td")
    const r4 = add(&p, &w, "td", Scope::Tree, all())
    for var i: i32 = 0; i < 100; ++i {
        mkdir(f"td/k{i}")
    }

    touch("td/held")
    mv("td/held", "tc/held")
    var got: [Completion] = []
    p.wait(&got, 5000000)
    var b = watch::Batch()
    for const c in got {
        unsafe w.take(&p, c, &b)
    }

    check(41, "close during a walk and with a held half", shut(&p, &w) == 1, log)
}

fn limits(@inout p: poll::Poller) panic(NetError!) {
    fresh("te")
    for var i: i32 = 0; i < 10; ++i {
        mkdir(f"te/d{i}")
    }

    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits { max_nodes: 8 })
    var limited = false
    try {
        add(&p, &w, "te", Scope::Tree, all())
    } catch e: IoError {
        limited = e.kind == ErrorKind::ResourceLimit
    }

    var log: [string]
    check(47, "max_nodes at add: ResourceLimit", limited && w.test_nodes() == 0, log)
    fresh("tf")
    const id = add(&p, &w, "tf", Scope::Tree, all())
    for var i: i32 = 0; i < 10; ++i {
        mkdir(f"tf/d{i}")
    }

    pump(&p, &w, &log, 50)
    check(47, "max_nodes later: Stopped with ResourceLimit", has(log, f"{id} X 12"), log)
    shut(&p, &w)
}

// A user who may read any directory sees no permission case.
fn privileged() -> bool {
    try {
        fresh("tpriv")
        fs::create_dir(OsStr::of("tpriv/x"), 0)
        var r = fs::DirReader::open(OsStr::of("tpriv/x"))
        fs::set_mode(OsStr::of("tpriv/x"), 0o755)
        return true
    } catch e {
        try {
            fs::set_mode(OsStr::of("tpriv/x"), 0o755)
        } catch f {
        }

        return false
    }
}

fn unreadable(@inout p: poll::Poller) panic(NetError!) {
    var log: [string]
    if privileged() {
        check(50, "unreadable directory (skipped: privileged user)", true, log)
        return
    }

    fresh("tg")
    mkdir("tg/a")
    mkdir("tg/a/locked")
    fs::set_mode(OsStr::of("tg/a/locked"), 0)
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "tg", Scope::Tree, all())
    pump(&p, &w, &log, 30)
    check(50, "unreadable at add: Rescan of its parent", has(log, f"{id} S a"), log)
    log.clear()
    fs::create_dir(OsStr::of("tg/a/later"), 0)
    pump(&p, &w, &log, 30)
    touch("tg/a/fine")
    pump(&p, &w, &log, 30)
    check(50, "unreadable later: Created, Rescan, events go on", has(log, f"{id} C a/later/") && has(log, f"{id} S a") && has(log, f"{id} C a/fine"), log)
    // 37 again: the add's own Rescan is not delivered once the watch is removed
    const gone = add(&p, &w, "tg", Scope::Tree, all())
    unsafe w.remove(&p, watch::WatchId { value: gone })
    log.clear()
    pump(&p, &w, &log, 30)
    var dead = false
    for const l in log {
        dead = dead || l.starts_with(f"{gone} ")
    }

    check(37, "a removed watch's pending events are dropped", !dead, log)
    fs::set_mode(OsStr::of("tg/a/locked"), 0o755)
    fs::set_mode(OsStr::of("tg/a/later"), 0o755)
    shut(&p, &w)
}

fn names(@inout p: poll::Poller) panic(NetError!) {
    fresh("th")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "th", Scope::Tree, all())
    var log: [string]
    var got: [Completion] = []
    var b = watch::Batch()
    // a name that is not UTF-8
    var h = fs::open(OsStr::from_bytes(b"th/\xFF\xFE"), fs::OpenOptions { write: true, create: true })
    var raw = false
    for var round: i32 = 0; round < 10; ++round {
        p.wait(&got, 5000000)
        for const c in got {
            unsafe w.take(&p, c, &b)
            for e in b {
                match e {
                    case .Created(const watch, const path, const entry) {
                        raw = raw || (path.size() == 2 && path.bytes()[0] == 0xFF && path.bytes()[1] == 0xFE)
                    }
                    default {
                    }
                }
            }
        }
    }

    check(52, "a name that is not UTF-8 comes as its bytes", raw, log)
    // 53: a path past PATH_MAX, built from records, and a 255-byte name
    var nm = ""
    for var i: i32 = 0; i < 255; ++i {
        nm.push_string("n")
    }

    var rel = ""
    for var i: i32 = 0; i < 18; ++i {
        rel = if rel.size() == 0 => nm.copy() else => f"{rel}/{nm}"
        // relative to the deepest directory made so far: the whole path is
        // past what one call takes
        if i == 0 {
            fs::set_current_dir(OsStr::of("th"))
        }

        mkdir(nm)
        fs::set_current_dir(OsStr::of(nm))

        pump(&p, &w, &log, 5)
    }

    log.clear()
    touch(nm)
    pump(&p, &w, &log, 40)
    check(53, "a path past PATH_MAX and a 255-byte name", has(log, f"{id} C {rel}/{nm}"), log)
    for var i: i32 = 0; i <= 18; ++i {
        fs::set_current_dir(OsStr::of(".."))
    }

    // 56: a hard link made and removed inside; a write through a second link
    touch("th/one")
    pump(&p, &w, &log, 20)
    log.clear()
    fs::hard_link(OsStr::of("th/one"), OsStr::of("th/two"))
    var h2 = fs::open(OsStr::of("th/two"), fs::OpenOptions { write: true })
    handle::write(h2.raw(), b"z")
    rm("th/two")
    pump(&p, &w, &log, 30)
    check(56, "hard link made, written through, removed", has(log, f"{id} C two") && has(log, f"{id} M two") && has(log, f"{id} D two"), log)
    shut(&p, &w)
}

fn two_pollers(@inout p: poll::Poller) panic(NetError!) {
    fresh("ti")
    var q = poll::Poller::create()
    var w1 = watch::Watcher()
    var w2 = watch::Watcher()
    open_watcher(&p, &w1, watch::Limits())
    unsafe w2.open(&q, 9, watch::Limits())
    const a = add(&p, &w1, "ti", Scope::Children, all())
    const b = unsafe w2.add(&q, OsStr::of("ti"), Scope::Children, all()).value
    touch("ti/x")
    var l1: [string]
    var l2: [string]
    pump(&p, &w1, &l1, 30)
    pump(&q, &w2, &l2, 30)
    check(59, "two watchers on two pollers", has(l1, f"{a} C x") && has(l2, f"{b} C x"), l1)
    shut(&p, &w1)
    shut(&q, &w2)
}

fn emfile(@inout p: poll::Poller) panic(NetError!) {
    var log: [string]
    eval if defined!(__linux__) {
        // the descriptor limit lowered under what is open: open fails with
        // the limit's kind, and the watcher stays closed
        var old: linux_types::KernelRlimit64
        var low: linux_types::KernelRlimit64
        unsafe linux_sys::prlimit64(0, posix_misc::RLIMIT_NOFILE, &null, unsafe &old)
        low.rlim_cur = 3
        low.rlim_max = old.rlim_max
        unsafe linux_sys::prlimit64(0, posix_misc::RLIMIT_NOFILE, unsafe &low, &null)
        var w = watch::Watcher()
        var limited = false
        try {
            open_watcher(&p, &w, watch::Limits())
        } catch e: IoError {
            limited = e.kind == ErrorKind::ResourceLimit
        }

        unsafe linux_sys::prlimit64(0, posix_misc::RLIMIT_NOFILE, unsafe &old, &null)
        check(48, "the descriptor limit at open", limited, log)
    }
}

fn race(@inout p: poll::Poller) panic(NetError!) {
    fresh("tr")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    var log: [string]
    var t = unsafe osthread::create(churn, &null, osthread::Options {})
    for var i: i32 = 0; i < 50; ++i {
        var id: u32 = 0
        try {
            id = add(&p, &w, "tr", Scope::Tree, all())
        } catch e {
        }

        pump(&p, &w, &log, 2)
        if id != 0 {
            unsafe w.remove(&p, watch::WatchId { value: id })
        }
    }

    __builtin_atomic_store(&racing, 0, MemoryOrder::Relaxed)
    osthread::join(t)
    pump(&p, &w, &log, 20)
    const id = add(&p, &w, "tr", Scope::Tree, all())
    log.clear()
    touch("tr/end")
    pump(&p, &w, &log, 30)
    check(10, "changes racing with add", has(log, f"{id} C end"), log)
    shut(&p, &w)
}

// 1 of the review: a subtree still waiting for its cover moved out of the
// directory whose Created waits for it, to a place nothing waits for: it
// reports through its own Created, after its whole subtree is covered.
fn moved_pending(@inout p: poll::Poller) panic(NetError!) {
    var log: [string]
    var good = true
    for var round: i32 = 0; round < 3 && good; ++round {
        fresh("tm")
        var w = watch::Watcher()
        open_watcher(&p, &w, watch::Limits())
        const id = add(&p, &w, "tm", Scope::Tree, all())
        // a first, then more directories than one take covers: the first
        // take watches and lists a, and b waits behind the others
        mkdir("tm/a")
        mkdir("tm/a/b")
        mkdir("tm/a/b/c")
        for var i: i32 = 0; i < 200; ++i {
            mkdir(f"tm/o{i}")
        }

        // the take that reads the records, then the one that walks: a is
        // watched and listed, b waits
        var got: [Completion] = []
        var b = watch::Batch()
        var walked = false
        for var turn: i32 = 0; turn < 20 && !walked; ++turn {
            p.wait(&got, 50000000)
            for const c in got {
                unsafe w.take(&p, c, &b)
                walked = walked || w.test_walked() != 0
            }
        }

        mv("tm/a/b", "tm/x")
        log.clear()
        for e in b {
            log.push(word(e))
        }


        var tries = 0
        while !has(log, f"{id} C x/") && tries < 100 {
            pump(&p, &w, &log, 5)
            tries += 1
        }

        // x's Created came after everything under it was covered
        touch("tm/x/c/f")
        pump(&p, &w, &log, 30)
        good = has(log, f"{id} C a/") && has(log, f"{id} C x/") && has(log, f"{id} C x/c/f") && w.test_open() == 0
        shut(&p, &w)
    }

    // a covered directory whose own Created waits for its subtree moved
    // into a directory whose origin waits too: that origin's Created comes
    // only after the moved subtree is covered and reports it, so the moved
    // directory gets no Created of its own
    for var round: i32 = 0; round < 3 && good; ++round {
        fresh("tq")
        var w = watch::Watcher()
        open_watcher(&p, &w, watch::Limits())
        const id = add(&p, &w, "tq", Scope::Tree, all())
        // the first walk covers a, q, a/p and q/r; a/p's 500 children keep
        // a waiting, and q/r/s waits behind them
        mkdir("tq/a")
        mkdir("tq/a/p")
        for var i: i32 = 0; i < 500; ++i {
            mkdir(f"tq/a/p/d{i}")
        }

        mkdir("tq/q")
        mkdir("tq/q/r")
        mkdir("tq/q/r/s")
        var got: [Completion] = []
        var b = watch::Batch()
        var walked = false
        for var turn: i32 = 0; turn < 20 && !walked; ++turn {
            p.wait(&got, 50000000)
            for const c in got {
                unsafe w.take(&p, c, &b)
                walked = walked || w.test_walked() != 0
            }
        }

        mv("tq/q", "tq/a/p/q")
        log.clear()
        for e in b {
            log.push(word(e))
        }

        var tries = 0
        while !has(log, f"{id} C a/") && tries < 100 {
            pump(&p, &w, &log, 5)
            tries += 1
        }

        touch("tq/a/p/q/r/s/f")
        pump(&p, &w, &log, 30)
        good = has(log, f"{id} C a/") && !has(log, f"{id} C a/p/q/") && has(log, f"{id} C a/p/q/r/s/f") && w.test_open() == 0
        shut(&p, &w)
    }

    check(91, "a waiting subtree moved out of its origin", good, log)
}

// the poller refused the resubmits of both reads (a held rename half
// keeps the timer read coming): every watch ends, nothing is in flight,
// and close ends the watcher at once, so it opens again
fn refused(@inout p: poll::Poller) panic(NetError!) {
    fresh("tz")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    const id = add(&p, &w, "tz", Scope::Tree, all())
    var log: [string]
    w.test_refuse(true)
    var rec: [u8]
    record(&rec, w.test_wd(watch::WatchId { value: id }), 0x40, 99, "q")
    var b = watch::Batch()
    w.test_feed(rec, &b)
    touch("tz/a")
    pump(&p, &w, &log, 100)
    unsafe w.close(&p)
    w.test_refuse(false)
    open_watcher(&p, &w, watch::Limits())
    var stopped = false
    for const l in log {
        stopped = stopped || l.starts_with(f"{id} X ")
    }

    check(96, "refused resubmits: Stopped, and close ends the watcher", stopped, log)
    check(96, "and it closes again with one false", shut(&p, &w) == 1, log)
}

// 9 of the review: the watch records stay bounded by the watches alive
fn slots(@inout p: poll::Poller) panic(NetError!) {
    fresh("ts")
    var w = watch::Watcher()
    open_watcher(&p, &w, watch::Limits())
    var log: [string]
    for var i: i32 = 0; i < 500; ++i {
        const id = add(&p, &w, "ts", Scope::Tree, all())
        try {
            add(&p, &w, "ts/none", Scope::Tree, all())
        } catch e {
        }

        unsafe w.remove(&p, watch::WatchId { value: id })
    }

    const id = add(&p, &w, "ts", Scope::Children, all())
    touch("ts/x")
    pump(&p, &w, &log, 30)
    check(92, "removed and failed watches give their records back", w.test_slots() <= 3 && has(log, f"{id} C x"), log)
    shut(&p, &w)
}

fn main() -> i32 {
    eval if defined!(POLL_EPOLL) {
        poll::test_allow_io_uring(false)
    }

    try {
        var p = poll::Poller::create()
        basics(&p)
        scopes(&p)
        add_errors(&p)
        overlap(&p)
        coalescing(&p)
        renames(&p)
        new_dirs(&p)
        overflow(&p)
        parser(&p)
        lifetime(&p)
        limits(&p)
        unreadable(&p)
        names(&p)
        two_pollers(&p)
        emfile(&p)
        race(&p)
        moved_pending(&p)
        slots(&p)
        refused(&p)
    } catch e {
        say("FAIL: raised")
        return 1
    }

    say("done")
    return failures
}

// RUN: rm -rf %t && mkdir -p %t/run %t/epoll
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -DKAIRO_SYS_TEST %s -o %t/watch.exe
// RUN: %kairo --sys-dir %t/sys -DKAIRO_SYS_TEST -DPOLL_EPOLL %s -o %t/watch_epoll.exe
// RUN: cd %t/run && %t/watch.exe | %FileCheck %s
// RUN: cd %t/epoll && %t/watch_epoll.exe | %FileCheck %s
// REQUIRES: shell, host-linux

// CHECK-NOT: FAIL
// CHECK: done
