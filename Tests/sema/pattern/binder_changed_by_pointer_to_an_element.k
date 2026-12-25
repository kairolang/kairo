// A pointer to an element of a list or a tuple is a pointer handed out: a write through it,
// or a call once it went anywhere, ends the binders matched in that element.

enum State { Name { v: string }, Done }

class Job {
    pub var state: State
    pub var ticks: i32
    pub var next:  *Job?
    pub fn Job(self) {
        self.state = State::Name { v: "four" }
        self.ticks = 0
        self.next  = null
    }

    fn clear(self) {
        self.state = State::Done
    }
}

fn noise() { }

fn of_a_tuple() -> usize {
    var t: (Job, i32) = (Job(), 1)
    var *q            = &t.0
    match t.0.state {
        case .Name(const v) {
            q->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't.0.state', which it was matched in
        }
        default { return 0 }
    }
}

fn of_a_list() -> usize {
    var xs: [Job] = [Job(), Job()]
    var *q        = &xs[0]
    match xs[0].state {
        case .Name(const v) {
            q->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn of_some_element(i: usize) -> usize {
    var xs: [Job] = [Job(), Job()]
    var *q        = &xs[i]
    match xs[0].state {
        case .Name(const v) {
            q->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn of_an_array() -> usize {
    var xs: [State; 2] = [State::Name { v: "four" }, State::Done]
    match xs[0] {
        case .Name(const v) {
            var *q = &xs[0]
            *q = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0]', which it was matched in
        }
        default { return 0 }
    }
}

fn in_the_arm() -> usize {
    var xs: [Job] = [Job(), Job()]
    match xs[0].state {
        case .Name(const v) {
            var *q = &xs[0]
            q->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn a_tuple_that_points_into_itself(o: *Job) -> usize {
    var t: (Job, *Job) = (Job(), o)
    t.1 = &t.0
    match t.0.state {
        case .Name(const v) {
            t.1->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't.0.state', which it was matched in
        }
        default { return 0 }
    }
}

fn matched_through_itself(o: *Job) -> usize {
    var t: (Job, *Job) = (Job(), o)
    t.1 = &t.0
    match t.1->state {
        case .Name(const v) {
            t.0.state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't.1->state', which it was matched in
        }
        default { return 0 }
    }
}

fn a_list_that_points_into_itself() -> usize {
    var xs: [Job] = [Job(), Job()]
    xs[1].next = &xs[0]
    match xs[0].state {
        case .Name(const v) {
            unwrap!(xs[1].next)->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn matched_by_the_pointer() -> usize {
    var xs: [Job] = [Job(), Job()]
    var *q        = &xs[0]
    match q->state {
        case .Name(const v) {
            xs[0].state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn kept_by_a_struct(@inout o: Job) -> usize {
    var xs: [Job] = [Job(), Job()]
    o.next = &xs[0]
    match xs[0].state {
        case .Name(const v) {
            noise()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0].state', which it was matched in
        }
        default { return 0 }
    }
}

fn picked(j: *Job) -> *Job {
    return j
}

// One given a pointer that is not followed may point anywhere.
fn given_another() -> usize {
    var xs: [Job] = [Job(), Job()]
    var k         = Job()
    var *q        = &xs[0]
    q = picked(&k)
    match k.state {
        case .Name(const v) {
            q->state = State::Done
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'k.state', which it was matched in
        }
        default { return 0 }
    }
}

fn given_another_and_a_method() -> usize {
    var xs: [Job] = [Job(), Job()]
    var k         = Job()
    var *q        = &xs[0]
    q = picked(&k)
    match k.state {
        case .Name(const v) {
            q->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'k.state', which it was matched in
        }
        default { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
