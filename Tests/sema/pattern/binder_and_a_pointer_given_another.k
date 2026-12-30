// A match through a pointer binds a part of what the pointer led to then. Once the pointer
// is given another object that is known, a write through it changes that one. One that
// leads back to the matched object ends the binder, and so does one that is not known.

enum State { Name { v: string }, Count { n: i64 }, Done }
class Job {
    pub var state: State
    pub fn Job(self, const s: string) {
        self.state = State::Name { v: s.copy() }
    }

    fn clear(self) {
        self.state = State::Done
    }
}

fn same(p: *Job) -> *Job {
    return p
}

fn a_method_of_another() -> usize {
    var j  = Job("four")
    var k  = Job("other")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p = &k
            p->clear()
            return v.size()
        }
        case _ { return 0 }
    }
}

fn a_field_of_another() -> usize {
    var j  = Job("four")
    var k  = Job("other")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p        = &k
            p->state = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn led_back() -> usize {
    var j  = Job("four")
    var k  = Job("other")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p = &k
            p = &j
            p->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to
        }
        case _ { return 0 }
    }
}

fn not_known() -> usize {
    var j  = Job("four")
    var *p = &j
    match p->state {
        case .Name(const v) {
            p = same(p)
            p->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to
        }
        case _ { return 0 }
    }
}

fn on_one_path(c: bool) -> usize {
    var j  = Job("four")
    var k  = Job("other")
    var *p = &j
    match p->state {
        case .Name(const v) {
            if c {
                p = &k
            }

            p->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to
        }
        case _ { return 0 }
    }
}

// What the parameter pointed at is not known, so it may be the one it is given.
fn matched_in_what_is_not_known(q: *Job, @inout k: Job) -> usize {
    var *p = q
    match p->state {
        case .Name(const v) {
            p = &k
            p->clear()
            return v.size()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to
        }
        case _ { return 0 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
