// A write through a pointer lands in the fields it names of what the pointer points at,
// and ends the binders matched there.

enum State { Name { v: string }, Count { n: i64 }, Done }
struct Reply { pub var status: i32 = 1; pub var body: State = State::Done }
extend Reply {
    fn clear(self) {
        self.status = 0
        self.body   = State::Done
    }
}

class Job {
    pub var state: State
    pub var reply: Reply
    pub fn Job(self) {
        self.state = State::Done
        self.reply = Reply { status: 1, body: State::Done }
    }
}

class Ring {
    pub var state: State
    pub var back:  *Ring
    pub fn Ring(self, back: *Ring) {
        self.state = State::Done
        self.back  = back
    }
}

fn emptied(@inout s: State) -> bool {
    s = State::Done
    return true
}

fn the_matched_field() -> usize {
    var j  = Job()
    var *p = &j
    match j.reply {
        case Reply(_, .Name(const v)) {
            p->reply.body = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn what_holds_it() -> usize {
    var j  = Job()
    var *p = &j
    match j.reply.body {
        case .Name(const v) {
            (p->reply).clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn by_a_guard() -> usize {
    var j  = Job()
    var *p = &j
    match j.state {
        case .Name(const v) where emptied(&p->state) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        case _ { return 0 }
    }
}

// 'q' points at a field: 'q->body' is 'j.reply.body'.
fn by_a_pointer_to_a_field() -> usize {
    var j  = Job()
    var *p = &j
    var *q = &p->reply
    match j.reply {
        case Reply(_, .Name(const v)) {
            q->body = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.reply.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn by_a_second_pointer(back: *Ring) -> usize {
    var r = Ring(back)
    r.back = &r
    var *p = &r
    match r.state {
        case .Name(const v) {
            p->back->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.state', which it was matched in
        }
        case _ { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
