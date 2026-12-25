// A method called on a field through a pointer ('p->slot.reset()') writes that field of what
// the pointer points at, as '(p->slot).reset()' does.

enum State { Name { v: string }, Done }
extend State {
    fn finish(self) {
        self = State::Done
    }
}

struct Slot { pub var a: i32? = null }
extend Slot {
    fn reset(self) {
        self.a = null
    }
}

struct Job {
    pub var state: State = State::Done
    pub var slot:  Slot  = Slot { a: 3 }
    pub var other: Slot  = Slot { a: 4 }
}

fn a_proven_field() -> i32 {
    var j  = Job { }
    var *p = &j
    if j.slot.a? {
        p->slot.reset()
        return j.slot.a
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'j.slot.a' may be null here
    }

    return 0
}

fn a_matched_field() -> usize {
    var j  = Job { state: State::Name { v: "four" } }
    var *p = &j
    match j.state {
        case .Name(const v) {
            p->state.finish()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn a_matched_element() -> usize {
    var js: [Job] = [Job { state: State::Name { v: "four" } }]
    var *p        = &js[0]
    match js[0].state {
        case .Name(const v) {
            p->state.finish()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'js[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn another_field() -> i32 {
    var j  = Job { }
    var *p = &j
    if j.slot.a? {
        p->other.reset()
        return j.slot.a
    }

    return 0
}

fn beside_the_matched_field() -> usize {
    var j  = Job { state: State::Name { v: "four" } }
    var *p = &j
    match j.state {
        case .Name(const v) {
            p->other.reset()
            return v.size()
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
