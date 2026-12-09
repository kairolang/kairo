// sys::watch's cost on Linux (the design's Tests/sys/bench row). The
// instructions sys spends per delivered event: inotify records fed to the
// watcher's parser as its read would hand them, 16 Modified records a
// feed, perf's user-space count over 20000 and 40000 feeds, divided by 16.
// The test hook's copy of the records into the watcher is in the count
// (about a third of it).
// No system call is made per event: the feed reads nothing and the batch
// is reused. Case 28 of the design runs beside it: a tree of 10 000
// directories renamed into a `Tree` is covered at most WALK_DIRS
// directories a take, and another watch's events flow meanwhile.

import sys::args
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::poll
import sys::poll::Completion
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

fn number(s: OsStr) -> u64 {
    var v: u64 = 0
    for const c in s.bytes() {
        v = v * 10 + (c - 0x30) as u64
    }

    return v
}

fn put_u32(@inout rec: [u8], v: u32) {
    rec.push((v & 0xFF) as u8)
    rec.push(((v >> 8) & 0xFF) as u8)
    rec.push(((v >> 16) & 0xFF) as u8)
    rec.push(((v >> 24) & 0xFF) as u8)
}

// one inotify record: the head, then the name padded to 16 bytes
fn record(@inout rec: [u8], wd: i32, mask: u32, const name: string) {
    put_u32(&rec, wd as u32)
    put_u32(&rec, mask)
    put_u32(&rec, 0)
    const len = (name.size() + 1 + 15) / 16 * 16
    put_u32(&rec, len as u32)
    const b = name.bytes()
    for var i: usize = 0; i < len; ++i {
        rec.push(if i < b.size() => b[i] else => 0)
    }
}

fn mkdir(const path: string) panic(FsError!) {
    fs::create_dir(OsStr::of(path), 0o755)
}

// `n` feeds of 16 IN_MODIFY records about 16 files of one Children watch
fn events(n: u64) panic(FsError!, SpawnError!, NetError!) -> i32 {
    // the runs of n and 2n share the directory
    try {
        mkdir("ev")
    } catch e: AlreadyExists {
    }
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 1, watch::Limits())
    const id = unsafe w.add(&p, OsStr::of("ev"), Scope::Children, watch::What())
    const wd = w.test_wd(id)
    var rec: [u8]
    for var i: i32 = 0; i < 16; ++i {
        record(&rec, wd, 0x2, f"file{i}")
    }

    var b = watch::Batch()
    var got: usize = 0
    for var k: u64 = 0; k < n; ++k {
        w.test_feed(rec, &b)
        got += b.count()
    }

    unsafe w.close(&p)
    var done: [Completion] = []
    for var round: i32 = 0; round < 100; ++round {
        p.wait(&done, 10000000)
        for const c in done {
            if !unsafe w.take(&p, c, &b) {
                return if got == (n * 16) as usize => 0 else => 2
            }
        }
    }

    return 2
}

// case 28
fn walk() panic(FsError!, SpawnError!, NetError!) -> i32 {
    mkdir("wa")
    mkdir("wb")
    mkdir("src")
    for var i: i32 = 0; i < 100; ++i {
        mkdir(f"src/d{i}")
        for var k: i32 = 0; k < 99; ++k {
            mkdir(f"src/d{i}/e{k}")
        }
    }

    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 1, watch::Limits())
    const a = unsafe w.add(&p, OsStr::of("wa"), Scope::Tree, watch::What())
    const b = unsafe w.add(&p, OsStr::of("wb"), Scope::Children, watch::What())
    fs::rename(OsStr::of("src"), OsStr::of("wa/src"), false)
    var got: [Completion] = []
    var batch = watch::Batch()
    var most: usize = 0
    var takes: i32 = 0
    var touched = false
    var other_at: i32 = -1 // the take that gave wb's Created
    var tree_at: i32 = -1  // the take that gave wa/src's Created
    for var round: i32 = 0; round < 5000 && tree_at < 0; ++round {
        p.wait(&got, 10000000)
        for const c in got {
            unsafe w.take(&p, c, &batch)
            takes += 1
            if w.test_walked() > most {
                most = w.test_walked()
            }

            for e in batch {
                match e {
                    case .Created(const watch, const path, const entry) {
                        if watch.value == b.value && other_at < 0 {
                            other_at = takes
                        }

                        if watch.value == a.value && (to_string(path) ?? "") == "src" {
                            tree_at = takes
                        }
                    }
                    default {
                    }
                }
            }

            // once the walk is under way, the other watch gets a change
            if !touched && w.test_walked() != 0 {
                touched = true
                var h = fs::open(OsStr::of("wb/x"), fs::OpenOptions { write: true, create: true })
                handle::close(h)
            }
        }
    }

    say(f"walk: at most {most} directories a take")
    say(f"walk: the other watch first {other_at >= 0 && other_at < tree_at}")
    say(f"walk: covered {tree_at > 0}")
    unsafe w.close(&p)
    for var round: i32 = 0; round < 100; ++round {
        p.wait(&got, 10000000)
        for const c in got {
            if !unsafe w.take(&p, c, &batch) {
                return 0
            }
        }
    }

    return 2
}

fn main() -> i32 {
    const what?  = args::get(1)
    const count? = args::get(3)
    if what == null {
        return 3
    }

    try {
        if (what ?? OsStr::of("")).bytes() == b"walk" {
            return walk()
        }

        return events(number(count ?? OsStr::of("0")))
    } catch {
        return 1
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -rf %t && mkdir -p %t/run %t/walk
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 -DKAIRO_SYS_TEST %s -o %t/watch_t
// RUN: cd %t/walk && %t/watch_t walk | %FileCheck --check-prefix=WALK %s
// WALK: walk: at most {{([1-9]|[1-5][0-9]|6[0-4])}} directories a take
// WALK-NEXT: walk: the other watch first true
// WALK-NEXT: walk: covered true
//
// The per-event count, where perf counts (the lit.local.cfg feature):
// RUN: %if perf %{ cd %t/run && python3 -c "import sys; sys.path.insert(0, '%S'); import run; e = run.per_op(lambda k: run.instructions('%t/watch_t', 'events', 'sys', k, True), 20000) / 16; print('watch event: %%s %%d' %% ('within' if round(e) <= int(sys.argv[1]) else 'over', int(sys.argv[1])) + ('' if round(e) <= int(sys.argv[1]) else '  FAIL (%%.1f)' %% e))" 880 | %FileCheck --check-prefix=EVENT %s %}
// EVENT: watch event: within
