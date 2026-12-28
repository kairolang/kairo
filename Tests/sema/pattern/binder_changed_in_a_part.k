// A guard that writes the part a pattern inside a pattern binds, or what holds it, ends the
// binders of the arms after it.

enum State { Name { v: string }, Count { n: i64 }, Done }
struct Reply { pub var status: i32; pub var body: State = State::Done }
struct Deep { pub var r: Reply; pub var k: i32 }

fn emptied(@inout s: State) -> bool {
    s = State::Done
    return true
}

fn answered(@inout r: Reply) -> bool {
    r = Reply { status: 2, body: State::Done }
    return true
}

fn the_part_itself(@inout d: Deep) -> usize {
    match d {
        case Deep(Reply(_, .Name(_)), _) where emptied(&d.r.body) && d.k == 70 {
            return 1
        } case Deep(Reply(_, .Name(const v)), _) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'd.r.body', which it was matched in
        }
        case _ { return 0 }
    }
}

fn what_holds_it(@inout d: Deep) -> usize {
    match d {
        case Deep(Reply(_, .Name(_)), _) where answered(&d.r) && d.k == 70 {
            return 1
        } case Deep(Reply(_, .Name(const v)), _) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'd.r.body', which it was matched in
        }
        case _ { return 0 }
    }
}

// The binder names all of the part the guard wrote in.
fn all_of_a_part(@inout d: Deep) -> i32 {
    match d {
        case Deep(Reply(_, .Name(_)), _) where emptied(&d.r.body) && d.k == 70 { return 1 }
        case Deep(const r, _) {
            return r.status
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'r' is read after a change to 'd.r', which it was matched in
        }
    }
}

fn an_element(@inout t: (State, i32)) -> usize {
    match t {
        case (.Name(const v), _) {
            t.0 = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't.0', which it was matched in
        }
        case _ { return 0 }
    }
}

fn all_of_a_tuple(@inout t: (State, i32)) -> usize {
    match t {
        case (.Name(_), _) where ({ t = (State::Done, 7); true }) && t.1 == 70 {
            return 1
        } case (.Name(const v), _) {
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't.0', which it was matched in
        }
        case _ { return 0 }
    }
}

class Job {
    pub var state: State
    pub fn Job(self) {
        self.state = State::Name { v: "one" }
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

fn an_owner_in_a_tuple(@inout t: (Owner, i32)) -> usize {
    match t.0->state {
        case .Name(const v) {
            t.0 = Owner()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't.0->state', which it was matched in
        }
        case _ { return 0 }
    }
}

struct Point { pub var x: i32; pub var y: i32 }
enum Where { At { p: Point }, Nowhere }
struct <T> Parcel { pub var code: i32; pub var body: T }

// The fields of one name lie one in the other: neither is a pointer.
fn a_part_of_its_own_name(@inout j: Parcel<Parcel<Where>>) -> i32 {
    match j.body.body {
        case .At(const p) {
            j.body = Parcel<Where> { code: 2, body: Where::Nowhere }
            return p.x
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'j.body.body', which it was matched in
        }
        default { return 0 }
    }
}

fn a_part_of_its_own_number(@inout t: ((i32, Where), (i32, Where))) -> i32 {
    match t.1.1 {
        case .At(const p) {
            t.1 = (2, Where::Nowhere)
            return p.x
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 't.1.1', which it was matched in
        }
        default { return 0 }
    }
}

// Two elements may hold one pointer.
fn where_two_elements_point(@inout t: (*Parcel<Where>, *Parcel<Where>)) -> i32 {
    match t.0->body {
        case .At(const p) {
            t.1->body = Where::Nowhere
            return p.x
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 't.0->body', which it was matched in
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
