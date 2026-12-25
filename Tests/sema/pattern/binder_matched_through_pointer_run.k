// A match through a pointer that may point elsewhere: a write to one of the objects it was
// given leaves the binder alone.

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

fn moved(@inout p: *Job, to: *Job) -> bool {
    p = to
    return true
}

fn same(p: *Job) -> *Job {
    return p
}

fn given_by_a_call() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    p = same(&k)
    match p->state {
        case .Name(const v) {
            j.state = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn given_on_one_path(c: bool) -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    if c {
        p = &k
    }

    match p->state {
        case .Name(const v) {
            j.state = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn passed_inout() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    moved(&p, &k)
    match p->state {
        case .Name(const v) where renamed(&j.state) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn through_its_address() -> usize {
    var j   = Job("one")
    var k   = Job("four")
    var *p  = &j
    var **q = &p
    *q = &k
    match p->state {
        case .Name(const v) where renamed(&j.state) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn by_a_closure() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    var go = fn ()|*p, *k| { *p = k }
    go()
    match p->state {
        case .Name(const v) where renamed(&j.state) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn swapped() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    var *q = &k
    (p, q) = (q, p)
    match p->state {
        case .Name(const v) where renamed(&j.state) {
            return v.size()
        }
        case _ { return 0 }
    }
}

// The first pass matches 'j', which holds no name; the second 'k'.
fn moved_by_the_loop() -> usize {
    var j        = Job("one")
    var k        = Job("four")
    var *p       = &j
    var n: usize = 0
    j.state = State::Done
    for i in 0..2 {
        match p->state {
            case .Name(const v) {
                j.state = State::Count { n: 1 }
                n += v.size()
            }
            case _ { }
        }

        p = &k
    }

    return n
}

// The guard writes only where its arm is taken.
fn written_where_taken() -> usize {
    var j  = Job("four")
    var *p = &j
    match p->state {
        case .Name(const v) where v.size() > 9 && renamed(&j.state) {
            return 1
        }
        case .Name(const v) { return v.size() }
        case _              { return 0 }
    }
}

fn moved_by_the_arm() -> usize {
    var j  = Job("four")
    var k  = Job("one")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p       = &k
            k.state = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn main() -> i32 {
    var right = given_by_a_call() == 4
        && given_on_one_path(true) == 4
        && passed_inout() == 4
        && through_its_address() == 4
        && by_a_closure() == 4
        && swapped() == 4
        && moved_by_the_loop() == 4
        && written_where_taken() == 4
        && moved_by_the_arm() == 4
    return if right => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
