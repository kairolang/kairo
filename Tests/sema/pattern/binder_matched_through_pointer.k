// A match through a pointer that points at one certain place reads that place: a change to
// it by its own name, or through another pointer, ends the binder.

enum State { Name { v: string }, Count { n: i64 }, Done }
struct Reply { pub var status: i32 = 1; pub var body: State = State::Done }
class Job {
    pub var state: State
    pub var reply: Reply
    pub var next:  *Job?
    pub fn Job(self, const s: string) {
        self.state = State::Name { v: s.copy() }
        self.reply = Reply { status: 1, body: State::Name { v: s.copy() } }
        self.next  = null
    }
}

fn renamed(@inout s: State) -> bool {
    s = State::Name { v: "a later, longer value" }
    return true
}

fn in_the_arm() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    p = &k
    match p->state {
        case .Name(const v) {
            renamed(&k.state)
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'k.state', which it was matched in
        }
        case _ { return 0 }
    }
}

fn in_the_guard() -> usize {
    var j  = Job("one")
    var *p = &j
    match (*p).reply {
        case Reply(_, .Name(const v)) where renamed(&j.reply.body) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

// The whole of what holds it.
fn all_of_it() -> usize {
    var j  = Job("one")
    var *p = &j
    match p->reply {
        case Reply(_, .Name(const v)) {
            j = Job("a later, longer value")
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

// The guard points 'p' elsewhere before the later arm: what was matched is still 'j.reply'.
fn moved_by_a_guard() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    match p->reply {
        case Reply(_, .Name(_)) where renamed(&j.reply.body) && ({ p = &k; true }) && k.reply.status == 7 {
            return 1
        } case Reply(_, .Name(const v)) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn moved_by_the_arm() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p       = &k
            j.state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        case _ { return 0 }
    }
}

fn checked_for_null() -> usize {
    var j        = Job("one")
    var p: *Job? = null
    p = &j
    if p? {
        match p->state {
            case .Name(const v) {
                j.state = State::Done
                return v.size()
                // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
            }
            case _ { return 0 }
        }
    }

    return 0
}

fn by_another_pointer() -> usize {
    var j  = Job("one")
    var *p = &j
    var *q = &p->reply
    match p->reply {
        case Reply(_, .Name(const v)) {
            q->body = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn along_two() -> usize {
    var k = Job("two")
    var j = Job("one")
    j.next = &k
    var *p  = &j
    var **q = &p
    match unwrap!((*q)->next)->state {
        case .Name(const v) {
            k.state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'k.state', which it was matched in
        }
        case _ { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
