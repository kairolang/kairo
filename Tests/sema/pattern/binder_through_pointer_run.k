// A match through a pointer: writes to another object, and to another field of the
// matched one, leave the binder alone.

import std::io::println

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

fn renamed(@inout s: State) -> bool {
    s = State::Name { v: "a later, longer value" }
    return true
}

fn counted(@inout n: i32) -> bool {
    n += 1
    return true
}

// 'p' points at 'k' where it is matched.
fn given_another_value() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    p = &k
    match p->state {
        case .Name(const v) {
            renamed(&j.state)
            return v.size()
        }
        case _ { return 0 }
    }
}

fn given_another_value_guard() -> usize {
    var j  = Job("one")
    var k  = Job("four")
    var *p = &j
    p = &k
    match p->state {
        case .Name(const v) where renamed(&j.state) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn through_two_pointers() -> usize {
    var d  = Job("four")
    var *p = &d
    var *q = &p->reply
    match q->body {
        case .Name(const v) where counted(&d.seen) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn another_field() -> usize {
    var j  = Job("four")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p->seen = 2
            return v.size()
        }
        case _ { return 0 }
    }
}

fn beside_the_payload() -> usize {
    var j  = Job("four")
    var *p = &j
    match p->reply {
        case Reply(_, .Name(const v)) {
            p->reply.status = 2
            return v.size()
        }
        case _ { return 0 }
    }
}

fn along_a_list() -> usize {
    var k = Job("four")
    var h = Job("one")
    h.next = &k
    var *p         = &h
    var sum: usize = 0
    while true {
        match p->state {
            case .Name(const v) {
                p->seen += 1
                sum += v.size()
            }
            case _ { }
        }

        if p->next == null {
            break
        }

        p = unwrap!(p->next)
    }

    return sum
}

fn main() -> i32 {
    println(
        f"{given_another_value()} {given_another_value_guard()} {through_two_pointers()}",
    )

    println(f"{another_field()} {beside_the_payload()} {along_a_list()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 4 4 4
// CHECK-NEXT: 4 4 7
