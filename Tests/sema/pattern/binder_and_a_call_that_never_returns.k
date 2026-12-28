// What a call that never returns wrote reaches no read of a binder: the paths that go on are
// those that did not make it.

enum State { Name { v: string }, Done }

class Job {
    pub var state: State

    fn Job(self) {
        self.state = State::Done
    }

    fn clear(self) -> bool {
        self.state = State::Done
        return true
    }

    fn fail(self) -> ! {
        self.state = State::Done
        crash!("fail")
    }
}

fn in_its_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where (if v.size() > 2 => true else => j.fail()) {
            return v.size()
        }
        default { return 0 }
    }
}

fn after_another_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where v.size() > 9 || (if v.size() < 7 => false else => j.fail()) {
            return 1
        }
        case .Name(const v) { return v.size() }
        default             { return 0 }
    }
}

fn in_the_arm(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n: usize = if v.size() > 2 => 1 else => j.fail()
            return v.size() + n
        }
        default { return 0 }
    }
}

fn written_where_it_goes_on(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where (if v.size() > 2 => j.clear() else => j.fail()) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn written_before(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            j.clear()
            var n: usize = if j.clear() => 1 else => j.fail()
            return v.size() + n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn caught(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            try {
                var n: usize = if v.size() > 2 => 1 else => j.fail()
                return n
            } catch {
                return v.size()
                // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
            }
        }
        default { return 0 }
    }
}

fn some() -> usize? {
    return 3
}

fn die() -> ! {
    crash!("die")
}

// The right side of '??' runs only where the left one is null.
fn written_before_a_right_side(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            j.clear()
            var n = some() ?? die()
            return v.size() + n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn written_before_a_crash(@inout j: Job, known: usize?) -> usize {
    match j.state {
        case .Name(const v) {
            j.clear()
            var n = known ?? crash!("none")
            return v.size() + n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn written_in_its_guard(@inout j: Job, go: bool?) -> usize {
    match j.state {
        case .Name(const v) where j.clear() && (go ?? die()) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn written_by_the_right_side(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n = some() ?? (if j.clear() => 1 else => 2)
            return v.size() + n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn written_by_one_that_never_returns(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n = some() ?? j.fail()
            return v.size() + n
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
