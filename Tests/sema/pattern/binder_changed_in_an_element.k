// A write to the element a binder was matched in, to one no literal tells from it, or to the
// list ends the binder.

import std

enum State { Name { v: string }, Done }
extend State {
    fn finish(self) {
        self = State::Done
    }

    fn is_done(const self) -> bool {
        match self {
            case .Done { return true }
            default    { return false }
        }
    }
}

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

fn by_a_method(@inout j: Job) -> usize {
    match j.jobs[0].state {
        case .Name(const v) {
            j.jobs[0].state.finish()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_a_pointer_to_the_field(@inout j: Job) -> usize {
    match j.jobs[0].state {
        case .Name(const v) {
            var *p = &j.jobs[0].state
            p->finish()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.jobs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn eaten(s: State) -> usize {
    return if (s.is_done()) => 1 else => 2
}

fn moved_out(@inout a: [State]) -> usize {
    match a[0] {
        case .Name(const v) {
            var n = eaten(std::move(a[0]))
            return v.size() + n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'a[0]', which it was matched in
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

// So does one of a class whose `op ->` points into itself.
struct Pair {
    pub var x: i64
    pub var y: i64
}

struct Two {
    pub var p: Pair
}

class Cell {
    pub var held: Two
    pub fn Cell(self, n: i64) {
        self.held = Two { p: Pair { x: n, y: n } }
    }

    pub fn op -> (const self) -> *const Two {
        return const &self.held
    }
}

fn a_new_cell() -> i64 {
    var c = Cell(5)
    match c->p {
        case const p {
            c = Cell(9)
            return p.x
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c->p', which it was matched in
        }
    }
}

fn a_new_cell_in_a_list() -> i64 {
    var cs: [Cell] = [Cell(5)]
    match cs[0]->p {
        case const p {
            cs[0] = Cell(9)
            return p.x
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'cs[0]->p', which it was matched in
        }
    }
}

fn a_new_list_of_cells() -> i64 {
    var cs: [Cell] = [Cell(5)]
    match cs[0]->p {
        case const p {
            cs = []
            return p.x
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'cs[0]->p', which it was matched in
        }
    }
}

// A record that holds a matched value of its own may be what its pointer leads to.
struct Loop {
    pub var next:  *Loop? = null
    pub var state: State  = State::Done
}

fn a_record_that_points_at_itself() -> usize {
    var t = Loop { state: State::Name { v: "four" } }
    t.next = &t
    match unwrap!(t.next)->state {
        case .Name(const v) {
            t = Loop { }
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to
        }
        default { return 0 }
    }
}

struct Box {
    pub var to: *Holder?
    pub var n:  i64
}

class Holder {
    pub var box: Box = Box { to: null, n: 5 }
    pub fn Holder(self) { }
}

fn a_record_reached_through_itself() -> i64 {
    var h = Holder()
    h.box.to = &h
    match unwrap!(h.box.to)->box {
        case const b {
            h.box = Box { to: null, n: 9 }
            return b.n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'b' is read after a change to
        }
    }
}

// What a method, a pointer or an '@inout' is given may lie in what its own pointer leads to.
struct Link {
    pub var to: *Ring?
    pub var n:  i64
}

struct Mid {
    pub var link: Link
}

class Ring {
    pub var mid: Mid = Mid { link: Link { to: null, n: 5 } }
    pub fn Ring(self) { }
}

extend Mid {
    fn changed(self) -> i64 {
        match unwrap!(self.link.to)->mid {
            case const m {
                self.link = Link { to: null, n: 9 }
                return m.link.n
                // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'm' is read after a change to
            }
        }
    }
}

fn by_a_pointer(r: *Mid) -> i64 {
    match unwrap!(r->link.to)->mid {
        case const m {
            r->link = Link { to: null, n: 9 }
            return m.link.n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'm' is read after a change to
        }
    }
}

fn by_an_inout(@inout r: Mid) -> i64 {
    match unwrap!(r.link.to)->mid {
        case const m {
            r.link = Link { to: null, n: 9 }
            return m.link.n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'm' is read after a change to
        }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
