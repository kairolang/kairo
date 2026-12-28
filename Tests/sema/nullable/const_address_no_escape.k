// 'const &x' makes a '*const T', which nothing writes through: a call after it leaves a
// checked 'x' proven, and a binder matched in it good.

enum State { Name { v: string }, Done }
struct Job {
    pub var state: State = State::Done
    pub var ticks: i32   = 0
    pub var last:  i32?  = null
}

fn noise() { }

fn proven() -> i32 {
    var j = Job { last: 3 }
    if j.last? {
        var c = const &j
        noise()
        return j.last + c->ticks
    }

    return 0
}

fn matched() -> usize {
    var j = Job { state: State::Name { v: "four" } }
    match j.state {
        case .Name(const v) {
            var c = const &j
            noise()
            return v.size() + (c->ticks as usize)
        }
        default { return 0 }
    }
}

fn taken_mutable() -> i32 {
    var j = Job { last: 3 }
    if j.last? {
        var p: [*Job] = [&j]
        noise()
        return j.last + p[0]->ticks
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'j.last' may be null here
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
