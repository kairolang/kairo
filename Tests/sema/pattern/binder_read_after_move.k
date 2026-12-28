// Moving the matched value away changes what a binder that names it in place
// reads, as any other write does (binder_read_after_change.k).
enum State {
    Name { v: string },
    Two { a: string, b: string },
    Count { n: i64 },
    Done,
}

struct Reply { pub var status: i32; pub var body: State = State::Done }

enum Outer { In { s: State }, Empty }

fn eat(s: State) -> usize { return 1 }
fn eat_outer(o: Outer) -> usize { return 1 }
fn eat_text(s: string) -> usize { return s.size() }

fn into_a_call(from: State) -> usize {
    var s = from
    match s {
        case .Name(const v) {
            var k = eat(s)
            return k + v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 's', which it was matched in
        }
        default { return 0 }
    }
}

fn into_a_local(from: State) -> usize {
    var s = from
    match s {
        case .Name(const v) {
            var t = s
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 's', which it was matched in
        }
        default { return 0 }
    }
}

fn out_of_a_struct(from: Reply) -> usize {
    var r = from
    match r {
        case Reply(_, .Name(const v)) {
            var k = eat(r.body)
            return k + v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
        }
        default { return 0 }
    }
}

fn of_an_outer_match(from: Outer) -> usize {
    var o = from
    match o {
        case .In(const s) {
            match s {
                case .Name(const v) {
                    var k = eat_outer(o)
                    return k + v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o', which it was matched in
                }
                default { return 0 }
            }
        }
        default { return 0 }
    }
}

fn of_a_tuple_element(from: State, n: i32) -> usize {
    var s = from
    match (n, s) {
        case (1, .Name(const v)) {
            var k = eat(s)
            return k + v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 's', which it was matched in
        }
        default { return 0 }
    }
}

fn read_first(from: State) -> usize {
    var s = from
    match s {
        case .Name(const v) {
            var n = v.size()
            return n + eat(s)
        }
        default { return 0 }
    }
}

// A copy keeps what it was given.
fn a_number(from: State) -> i64 {
    var s = from
    match s {
        case .Count(const n) {
            eat(s)
            return n
        }
        default { return 0 }
    }
}

fn another_field(from: Reply) -> i32 {
    var r = from
    match r {
        case Reply(const status, const body) {
            eat(r.body)
            return status
        }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
