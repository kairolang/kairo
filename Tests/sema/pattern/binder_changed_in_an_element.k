// A write to the element a binder was matched in, to one no literal tells from it, or to the
// list ends the binder.

enum State { Name { v: string }, Done }

class Job {
    pub var state: State
    pub var jobs:  [Job]

    fn Job(self) {
        self.state = State::Done
    }
}

const ANOTHER: usize = 1

fn at(i: usize) -> usize {
    return i
}

fn the_same_one(@inout j: Job) -> usize {
    match j.jobs[0].state {
        case .Name(const v) {
            j.jobs[0].state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn one_not_known(@inout j: Job) -> usize {
    match j.jobs[0].state {
        case .Name(const v) {
            j.jobs[at(0)].state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

// Only a number written in the brackets tells an element: a name for one does not.
fn a_constant(@inout j: Job) -> usize {
    match j.jobs[0].state {
        case .Name(const v) {
            j.jobs[ANOTHER].state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn matched_in_one_not_known(@inout j: Job) -> usize {
    match j.jobs[at(0)].state {
        case .Name(const v) {
            j.jobs[0].state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[at(0)].state', which it was matched in
        }
        default { return 0 }
    }
}

fn a_new_one(@inout j: Job) -> usize {
    match j.jobs[0].state {
        case .Name(const v) {
            j.jobs.push(Job())
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn of_an_array(@inout a: [State; 2]) -> usize {
    match a[0] {
        case .Name(const v) {
            a[at(0)] = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'a[0]', which it was matched in
        }
        default { return 0 }
    }
}

fn of_a_list_in_a_list(@inout a: [[State; 2]; 2]) -> usize {
    match a[0][1] {
        case .Name(const v) {
            a[at(0)][1] = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'a[0][1]', which it was matched in
        }
        default { return 0 }
    }
}

// Two elements may hold one pointer.
fn where_two_point(@inout a: [*Job; 2]) -> usize {
    match a[0]->state {
        case .Name(const v) {
            a[1]->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'a[0]->state', which it was matched in
        }
        default { return 0 }
    }
}

// A new value of a class that owns what its `op ->` points at frees the old one.
class Owner {
    priv var p: *Job

    pub fn Owner(self) {
        self.p = @create Job()
    }

    @move pub fn Owner(self, other: Self) {
        self.p  = other.p
        other.p = @create Job()
    }

    pub fn op -> (self) -> *Job {
        return self.p
    }

    fn op finally (self) {
        @destroy self.p
    }
}

fn a_new_list_of_owners(@inout os: [Owner]) -> usize {
    match os[0]->state {
        case .Name(const v) {
            os = []
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'os[0]->state', which it was matched in
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
