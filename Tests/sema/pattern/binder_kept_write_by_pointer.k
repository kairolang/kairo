// A write through a pointer to the matched object, to a field beside the one that was
// matched, leaves the binder alone.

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
    pub var seen:  i32
    pub var next:  *Job?
    pub fn Job(self, const s: string) {
        self.state = State::Name { v: s.copy() }
        self.reply = Reply { status: 1, body: State::Name { v: s.copy() } }
        self.seen  = 0
        self.next  = null
    }
}

fn bump(@inout n: i32) {
    n += 1
}

fn assigned() -> usize {
    var j  = Job("four")
    var *p = &j
    match j.state {
        case .Name(const v) {
            p->seen = 2
            p->seen += 1
            return v.size()
        }
        case _ { return 0 }
    }
}

fn passed() -> usize {
    var j  = Job("four")
    var *p = &j
    match j.state {
        case .Name(const v) {
            bump(&p->seen)
            bump(&(*p).reply.status)
            return v.size()
        }
        case _ { return 0 }
    }
}

fn by_a_method() -> usize {
    var j  = Job("four")
    var *p = &j
    match j.state {
        case .Name(const v) {
            p->reply.clear()
            (p->reply).clear()
            return v.size()
        }
        case _ { return 0 }
    }
}

fn beside_the_payload() -> usize {
    var j  = Job("four")
    var *p = &j
    match j.reply {
        case Reply(_, .Name(const v)) {
            p->reply.status = 2
            return v.size()
        }
        case _ { return 0 }
    }
}

fn by_a_copy_of_the_pointer(c: bool) -> usize {
    var j  = Job("four")
    var k  = Job("one")
    var *p = &k
    if c {
        p = &j
    }

    var *q = p
    match j.state {
        case .Name(const v) {
            q->seen = 2
            return v.size()
        }
        case _ { return 0 }
    }
}

fn of_an_element() -> usize {
    var xs:    [Job]      = [Job("four"), Job("one")]
    var t:     (Job, i32) = (Job("four"), 1)
    var *p                = &xs[0]
    var *other            = &xs[1]
    var *q                = &t.0
    match xs[0].state {
        case .Name(const v) {
            p->seen = 2
            bump(&q->reply.status)
            other->next  = p
            q->seen      = 2
            other->state = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn main() -> i32 {
    var right = assigned() == 4
        && passed() == 4
        && by_a_method() == 4
        && beside_the_payload() == 4
        && by_a_copy_of_the_pointer(true) == 4
        && of_an_element() == 4
    return if right => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
