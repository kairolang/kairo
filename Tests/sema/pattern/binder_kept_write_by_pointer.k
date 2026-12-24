// The match names 'j.state' and the arm writes 'j.seen' through a pointer. Refused while
// a write through a pointer counts for the whole of what it points at.

enum State { Name { v: string }, Count { n: i64 }, Done }
struct Reply { pub var status: i32 = 1; pub var body: State = State::Done }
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

fn f() -> usize {
    var j  = Job("four")
    var *p = &j
    match j.state {
        case .Name(const v) {
            p->seen = 2
            return v.size()
        }
        case _ { return 0 }
    }
}

fn main() -> i32 {
    return if f() == 4 => 0 else => 1
}

// --- lit wiring ---
// XFAIL: *
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
