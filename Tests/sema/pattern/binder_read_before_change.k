// What stays legal around a binder that names its payload in place: reading it and
// then changing what was matched, keeping a copy, a call that only reads, a
// change to something else, a binder that is a copy.
struct Point { pub var x: i32; pub var y: i32 }

enum State {
    Name { v: string },
    At { p: Point },
    Count { n: i64 },
    Done,
}

class Job {
    pub var state: State
    pub var ticks: i32

    fn Job(self) { self.state = State::Done; self.ticks = 0 }

    fn finish(self) { self.state = State::Done }
    fn stop(self) -> usize { self.state = State::Done; return 1 }
    fn clear(self) -> bool { self.state = State::Done; return true }
    fn look(const self) -> usize { return 1 }
}

fn add(const s: string, n: usize) -> usize { return s.size() + n }

fn then_finish(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n = v.size()
            j.finish()
            return n
        }
        default { return 0 }
    }
}

fn kept(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var mine = v.copy()
            j.finish()
            return mine.size()
        }
        default { return 0 }
    }
}

fn reads_and_neighbours(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n = j.look()
            j.ticks += 1
            j.ticks  = 4
            return n + v.size()
        }
        default { return 0 }
    }
}

fn copies(@inout j: Job) -> i64 {
    match j.state {
        case .Count(const n) { j.finish(); return n }
        case .At(var p) { j.finish(); return p.x }
        default { return 0 }
    }
}

fn make() -> State { return State::Name { v: "made" } }

fn of_a_call(@inout j: Job) -> usize {
    match make() {
        case .Name(const v) { j.finish(); return v.size() }
        default { return 0 }
    }
}

fn last_pass(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            for c in v {
                if c == 'x' {
                    j.finish()
                    return 1
                }
            }

            return v.size()
        }
        default { return 0 }
    }
}

fn a_guard_that_reads(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.look() == 1 && v.size() > 2 { return v.size() }
        case .Name(const v) { return v.size() }
        default { return 0 }
    }
}

fn argument_before(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) { return add("a", v.size()) + j.stop() }
        default { return 0 }
    }
}

const FIXED: State = State::Count { n: 3 }

fn a_constant() -> usize {
    match FIXED {
        case .Name(const v) { return add(v, 1) + add(v, 2) }
        default { return 0 }
    }
}

fn next_state(@inout j: Job) {
    match j.state {
        case .Name(const v) { j.state = State::Count { n: v.size() as i64 } }
        default { }
    }
}

class Node {
    pub var state: State
    pub var next: *Node?

    fn Node(self) { self.state = State::Done; self.next = null }
}

fn pointer_moved_on(p: *Node) -> usize {
    var *cur = p
    match cur->state {
        case .Name(const v) {
            if cur->next? { cur = unwrap!(cur->next) }
            return v.size()
        }
        default { return 0 }
    }
}

fn another_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            var sum = 0
            for var i: usize = 0; i < xs.size(); ++i {
                match xs[i] {
                    case .Count(const n) { sum += n as i32 }
                    default { }
                }
            }

            return v.size() + (sum as usize)
        }
        default { return 0 }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
