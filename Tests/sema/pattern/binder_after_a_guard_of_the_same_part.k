// A guard that may write what a later arm reads ends its binders wherever one value can
// match both patterns: they agree in each field, or one of them tests nothing there.

enum State { Name { v: string }, Count { n: i64 }, Done }
enum Box { Some { s: State }, Empty }
struct Reply { pub var status: i32 = 1; pub var body: State = State::Done }

fn emptied(@inout s: State) -> bool {
    s = State::Done
    return true
}

fn unboxed(@inout b: Box) -> bool {
    b = Box::Empty
    return true
}

fn the_same_variant(@inout r: Reply) -> usize {
    match r {
        case Reply(1, .Name(_)) where emptied(&r.body) && r.status == 7 {
            return 1
        } case Reply(_, .Name(const v)) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn no_test_in_the_guarded_arm(@inout r: Reply) -> usize {
    match r {
        case Reply(1, _) where emptied(&r.body) && r.status == 7 {
            return 1
        } case Reply(_, .Name(const v)) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn one_of_two_patterns(@inout r: Reply) -> usize {
    match r {
        case Reply(1, .Count(_)), Reply(1, .Name(_)) where emptied(&r.body) && r.status == 7 {
            return 1
        } case Reply(1, .Name(const v)) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn in_a_payload(@inout b: Box) -> usize {
    match b {
        case .Some(_) where unboxed(&b) && false { return 1 }
        case .Some(.Name(const v))               { return v.size() }
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'b', which it was matched in
        case _ {
            return 0
        }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
