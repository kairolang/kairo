// A binder matched in an element of a list that lies in an element of another ends at a write to
// either element, or to the inner list.

enum State { Name { v: string }, Done }

class Job {
    pub var state: State
    pub var jobs:  [Job]

    fn Job(self) {
        self.state = State::Done
    }
}

fn at(i: usize) -> usize {
    return i
}

fn of_an_element_in_an_element(@inout j: Job) -> usize {
    match j.jobs[0].jobs[1].state {
        case .Name(const v) {
            j.jobs[0].jobs[at(1)].state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].jobs[1].state', which it was matched in
        }
        default { return 0 }
    }
}

fn a_new_list_in_an_element(@inout j: Job) -> usize {
    match j.jobs[0].jobs[1].state {
        case .Name(const v) {
            j.jobs[0].jobs = []
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].jobs[1].state', which it was matched in
        }
        default { return 0 }
    }
}

fn a_new_element_around_it(@inout j: Job) -> usize {
    match j.jobs[0].jobs[1].state {
        case .Name(const v) {
            j.jobs[0] = Job()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].jobs[1].state', which it was matched in
        }
        default { return 0 }
    }
}

fn another_inner_one(@inout j: Job) -> usize {
    match j.jobs[0].jobs[1].state {
        case .Name(const v) {
            j.jobs[0].jobs[0].state = State::Done
            j.jobs[1].jobs[1].state = State::Done
            return v.size()
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
