// Every name of sys::watch, written once for every target.

import sys::error::*
import sys::os_str::*
import sys::poll
import sys::poll::Completion
import sys::watch
import sys::watch::Event
import sys::watch::Scope

fn kind(e: Event) -> i32 {
    match e {
        case .Created(const watch, const path, const entry) {
            return 0
        }
        case .Removed(const watch, const path, const entry) {
            return 1
        }
        case .Modified(const watch, const path) {
            return 2
        }
        case .Metadata(const watch, const path) {
            return 3
        }
        case .Renamed(const watch, const from, const to, const entry) {
            return 4
        }
        case .Rescan(const watch, const path) {
            return 5
        }
        case .Stopped(const watch, const error) {
            return 6
        }
    }
}

fn run() panic(NetError!) -> i32 {
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 1, watch::Limits { buffer_bytes: 16384, max_nodes: 100 })
    const a = unsafe w.add(&p, OsStr::of("."), Scope::Tree, watch::What { content: true, metadata: true })
    const b = unsafe w.add(&p, OsStr::of("x"), Scope::Entry, watch::What())
    const c = unsafe w.add(&p, OsStr::of("."), Scope::Children, watch::What { content: false })
    var got: [Completion] = []
    var batch = watch::Batch()
    var n: i32 = 0
    p.wait(&got, 1000000)
    for const done in got {
        if unsafe w.take(&p, done, &batch) {
            for e in batch {
                n += kind(e)
            }

            if batch.count() != 0 {
                n += kind(batch[0])
            }
        }
    }

    unsafe w.remove(&p, b)
    unsafe w.close(&p)
    return n + (a.value + c.value + watch::PAIR_WINDOW as u32) as i32
}

fn main() -> i32 {
    try {
        return run()
    } catch e {
        return 1
    }
}
