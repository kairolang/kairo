// A guard that writes a field beside the one a pattern inside a pattern binds leaves that
// binder alone, however deep the two lie.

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

struct <T> Parcel { pub var code: i32; pub var body: T }

// The arm's own guard, in a generic record.
fn opened(@inout p: Parcel<Reply>) -> usize {
    match p {
        case Parcel(_, Reply(_, .Name(const v))) where counted(&p.body.status) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn opened_later(@inout p: Parcel<Reply>) -> usize {
    match p {
        case Parcel(_, Reply(_, .Name(_))) where counted(&p.body.status) && p.code == 70 {
            return 1
        } case Parcel(_, Reply(_, .Name(const v))) {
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
    var p = Parcel<Reply> { code: 1, body: Reply { status: 1, body: State::Name { v: "four" } } }
    return if f() == 4 && opened(&p) == 4 && opened_later(&p) == 4 => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
