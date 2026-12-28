// A guard runs only where its own pattern matched, and what a match tested it does not
// test again. So a guard writes nothing that a later arm reads when the two patterns differ
// in a field, an element or a payload: no value matches both.
import std::io::println

enum State { Name { v: string }, Count { n: i64 }, Done }
enum Box { Some { s: State }, Empty }
struct Reply { pub var status: i32 = 1; pub var body: State = State::Done }

fn emptied(@inout s: State) -> bool {
    s = State::Count { n: 4096 }
    return true
}

fn unboxed(@inout b: Box) -> bool {
    b = Box::Empty
    return true
}

fn taken(s: string) -> bool {
    return s.size() == 70
}

fn in_a_field(@inout r: Reply) -> i64 {
    match r {
        case Reply(1, .Name(_)) where emptied(&r.body) && r.status == 7 {
            return 1
        }
        case Reply(2, _)        { return 2 }
        case Reply(_, .Count(const n)) {
            return n
        }
        case Reply(_, .Name(_)) { return 8 }
        case _ {
            return 0
        }
    }
}

fn beside_a_number(@inout r: Reply) -> usize {
    match r {
        case Reply(1, _) where emptied(&r.body) && r.status == 7 {
            return 1
        } case Reply(2, .Name(const v)) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn in_a_payload(@inout b: Box) -> usize {
    match b {
        case .Some(.Count(_)) where unboxed(&b) && false {
            return 1
        }
        case .Some(.Name(const v)) { return v.size() }
        case .Some(_)              { return 9 }
        case .Empty                { return 0 }
    }
}

fn in_a_tuple(@inout s: State, k: i32) -> usize {
    match (k, s) {
        case (1, .Count(_)) where emptied(&s) && k == 7 {
            return 1
        }
        case (_, .Name(const v)) { return v.size() }
        case (1, .Count(_))      { return 9 }
        case _ {
            return 0
        }
    }
}

fn a_local_moved_in_the_guard(const r: Reply) -> usize {
    var s: string = "local"
    match r {
        case Reply(_, .Count(_)) where taken(s) { return 1 }
        case Reply(_, .Name(_))                 { return s.size() }
        case _ {
            return 0
        }
    }
}

fn named(status: i32) -> Reply {
    return Reply { status: status, body: State::Name { v: "four" } }
}

fn counts(n: i64) -> Reply {
    return Reply { status: 1, body: State::Count { n: n } }
}

fn main() -> i32 {
    var a = named(1)
    var b = counts(5)
    var c = named(2)
    println(f"{in_a_field(&a)} {in_a_field(&b)} {beside_a_number(&c)}")
    var full  = Box::Some { s: State::Name { v: "four" } }
    var other = Box::Some { s: State::Count { n: 5 } }
    println(f"{in_a_payload(&full)} {in_a_payload(&other)}")
    var s = State::Name { v: "four" }
    var t = State::Count { n: 5 }
    println(f"{in_a_tuple(&s, 1)} {in_a_tuple(&t, 1)}")
    println(
        f"{a_local_moved_in_the_guard(named(1))} {a_local_moved_in_the_guard(counts(5))}",
    )

    return 0
}

// RUN-OUT: 8 5 4
// RUN-OUT-NEXT: 4 9
// RUN-OUT-NEXT: 4 9
// RUN-OUT-NEXT: 5 0

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=RUN-OUT
