// The guard of the first arm writes a field beside the one the second arm binds, two
// levels down. Refused while a pattern inside a pattern marks the whole of its record.

enum State { Name { v: string }, Count { n: i64 }, Done }
struct Reply { pub var status: i32 = 1; pub var body: State = State::Done }
class Job {
    pub var state: State
    pub var reply: Reply
    pub var seen:  i32
    pub fn Job(self, const s: string) {
        self.state = State::Name { v: s.copy() }
        self.reply = Reply { status: 1, body: State::Name { v: s.copy() } }
        self.seen  = 0
    }
}

struct Deep { pub var r: Reply; pub var k: i32 }

fn counted(@inout n: i32) -> bool {
    n += 1
    return true
}

fn walk(@inout d: Deep) -> usize {
    match d {
        case Deep(Reply(_, .Name(_)), _) where counted(&d.r.status) && d.r.status == 70 {
            return 1
        } case Deep(Reply(_, .Name(const v)), _) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn f() -> usize {
    var d = Deep { r: Reply { status: 1, body: State::Name { v: "four" } }, k: 2 }
    return walk(&d)
}

fn main() -> i32 {
    return if f() == 4 => 0 else => 1
}

// --- lit wiring ---
// XFAIL: *
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
