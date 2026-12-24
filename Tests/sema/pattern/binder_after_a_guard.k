// A guard that may write the matched value ends the binders of a later arm it
// falls through to, also where nothing before it binds a value in place.
enum State {
    Name { v: string },
    Count { n: i64 },
    Done,
}

class Job {
    pub var state: State

    fn Job(self) { self.state = State::Done }
    fn wipe(self, n: i64) -> bool { self.state = State::Done; return n % 2 == 1 }
}

fn first_match(@inout j: Job) -> i64 {
    match j.state {
        case .Count(const n) where j.wipe(n) { return n * 10 }
        case .Count(const n) { return n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'n' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: 'j.state' may be changed here
// DIAG: note [I900N]: a guard that may change 'j.state' runs before this arm reads 'n' from it; test inside the arm, or match a copy
        default { return 0 }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
