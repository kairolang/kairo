// A `const` binder of a payload that is no plain value, and a `var` one of a
// type that cannot be copied, name the payload where it lies. Reading one after
// something may have changed what was matched is an error, however the change is
// written: an assignment, a call that takes the owner as a mutable `self`, a
// guard, an argument typed after the binder, the last pass of a loop.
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

fn by_assignment(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            j.state = State::Done
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_method(@inout j: Job) -> usize {
    match j.state {
        case .Name(var v) {
            j.finish()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn struct_payload(@inout j: Job) -> i32 {
    match j.state {
        case .At(const p) {
            j.finish()
            return p.x
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_later_argument(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) { return add(v, j.stop()) }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn in_a_match_value(@inout j: Job) -> usize {
    return match j.state {
        case .Name(const v) => j.stop() + v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default => 0
    }
}

fn by_its_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.clear() { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn by_an_earlier_guard(@inout j: Job) -> i64 {
    match j.state {
        case .Done where j.clear() { return 1 }
        case .Count(const n) { return n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'n' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn whole_value(s: string) -> usize {
    var t = s
    match t {
        case "x" { return 0 }
        case const v {
            t = "changed"
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't', which it was matched in
        }
    }
}

enum Outer { In { s: State }, Empty }

fn nested_pattern(@inout o: Outer) -> usize {
    match o {
        case .In(.Name(const v)) {
            o = Outer::Empty
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o', which it was matched in
        }
        default { return 0 }
    }
}

fn nested_match(@inout o: Outer) -> usize {
    match o {
        case .In(const s) {
            match s {
                case .Name(const v) {
                    o = Outer::Empty
                    return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o.s', which it was matched in
                }
                default { return 0 }
            }
        }
        default { return 0 }
    }
}

fn next_pass(@inout j: Job) -> usize {
    var n: usize = 0
    match j.state {
        case .Name(const v) {
            for var i = 0; i < 2; ++i {
                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
                j.finish()
            }
        }
        default { }
    }

    return n
}

fn while_walked(@inout j: Job) -> i32 {
    var n = 0
    match j.state {
        case .Name(const v) {
            for c in v {
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
                n += 1
                j.finish()
            }
        }
        default { }
    }

    return n
}

fn at_the_exit(@inout j: Job) -> usize {
    var n: usize = 0
    match j.state {
        case .Name(const v) {
            finally { n = v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
            j.finish()
        }
        default { }
    }

    return n
}

fn through_a_pointer(p: *Job) -> usize {
    match p->state {
        case .Name(const v) {
            p->finish()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to '(*p).state', which it was matched in
        }
        default { return 0 }
    }
}

fn an_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            xs[0] = State::Done
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs', which it was matched in
        }
        default { return 0 }
    }
}

var shared: State = State::Done

fn say() { }

fn a_global() -> usize {
    match shared {
        case .Name(const v) {
            say()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'shared', which it was matched in
        }
        default { return 0 }
    }
}

enum <T> Slot { Full { v: T }, Free }

fn <T> generic(@inout s: Slot<T>, const o: T) -> bool {
    match s {
        case .Full(const v) {
            s = Slot<T>::Free
            return &v == &o
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 's', which it was matched in
        }
        default { return false }
    }
}

fn instance() -> bool {
    var s = Slot<i32>::Full { v: 1 }
    return generic(&s, 2)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
