// The members of a union lie in the same bytes: a write to one ends a binder matched in
// another. A write beside the union, or to another part of the same member, does not.

struct Pair { pub var x: i64; pub var y: i64 }
enum State { Two { a: Pair }, One { n: i64 }, Off }
struct Both { pub var state: State = State::Off; pub var seen: i64 }
union Store { pub var both: Both; pub var words: [i64; 4]; pub var next: *Pair }

class Job {
    pub var store: Store
    pub var ticks: i64

    fn Job(self) {
        self.store = Store { both: Both { state: State::Two { a: Pair { x: 5, y: 6 } }, seen: 0 } }
        self.ticks = 0
    }
}

fn filled(@inout w: [i64; 4]) -> bool {
    w[0] = 99
    return true
}

fn by_its_name(@inout j: Job) -> i64 {
    match j.store.both.state {
        case .Two(const a) {
            j.store.words[1] = 99
            return a.x + a.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'a' is read after a change to 'j.store.both.state', which it was matched in
        }
        default { return 0 }
    }
}

fn through_a_pointer() -> i64 {
    var j  = Job()
    var *p = &j
    match j.store.both.state {
        case .Two(const a) {
            p->store.words[1] = 99
            return a.x + a.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'a' is read after a change to 'j.store.both.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_its_guard(@inout j: Job) -> i64 {
    match j.store.both.state {
        case .Two(const a) where filled(&j.store.words) {
            return a.x + a.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'a' is read after a change to 'j.store.both.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_an_earlier_guard(@inout j: Job) -> i64 {
    match j.store.both.state {
        case .Two(_) where filled(&j.store.words) && j.ticks == 7 {
            return 1
        } case .Two(const a) {
            return a.x + a.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'a' is read after a change to 'j.store.both.state', which it was matched in
        }
        default { return 0 }
    }
}

fn beside_the_union(@inout j: Job) -> i64 {
    match j.store.both.state {
        case .Two(const a) {
            j.ticks = 3
            return a.x + a.y
        }
        default { return 0 }
    }
}

fn beside_it_in_the_member(@inout j: Job) -> i64 {
    match j.store.both.state {
        case .Two(const a) {
            j.store.both.seen = 3
            return a.x + a.y
        }
        default { return 0 }
    }
}

union Link { pub var a: *Job; pub var b: *Job }

fn behind_another_member() -> i64 {
    var j = Job()
    var u = Link { a: &j }
    match u.a->store.both.state {
        case .Two(const a) {
            u.b->store.both.state = State::Off
            return a.x + a.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'a' is read after a change to 'u.a->store.both.state', which it was matched in
        }
        default { return 0 }
    }
}

fn where_a_member_points(@inout j: Job) -> i64 {
    match j.store.both.state {
        case .Two(const a) {
            j.store.next->x = 3
            return a.x + a.y
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
