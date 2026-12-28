// A binder of a type that is stored in no byte and copies as nothing reads the same whatever
// is written over what it was matched in. One whose value ends with it is no such binder.

enum One { Only }
struct Empty { }
extend Empty {
    fn seven(const self) -> i64 {
        return 7
    }
}

class Ends {
    fn Ends(self) { }
    fn op finally (self) { }
    fn eight(const self) -> i64 {
        return 8
    }
}

struct <T> Tag { }
extend <T> Tag<T> {
    fn nine(const self) -> i64 {
        return 9
    }
}

enum Held { P { o: One? }, Q { e: Empty }, R { e: Ends }, S { t: Tag<i32> }, Free }

class Job {
    pub var h: Held
    fn Job(self) {
        self.h = Held::Free
    }

    fn wipe(self) -> bool {
        self.h = Held::Free
        return true
    }
}

fn take(h: Held) { }

fn a_nullable_enum(@inout j: Job) -> bool {
    match j.h {
        case .P(const o) {
            j.wipe()
            return o?
        }
        default { return false }
    }
}

fn a_struct(@inout j: Job) -> i64 {
    match j.h {
        case .Q(const e) {
            j.wipe()
            return e.seven()
        }
        default { return -1 }
    }
}

fn after_its_guard(@inout j: Job) -> i64 {
    match j.h {
        case .Q(const e) where j.wipe() {
            return e.seven()
        }
        default { return -1 }
    }
}

fn an_instance(@inout j: Job) -> i64 {
    match j.h {
        case .S(const t) {
            j.wipe()
            return t.nine()
        }
        default { return -1 }
    }
}

fn after_a_move() -> i64 {
    var k = Held::Q { e: Empty {} }
    match k {
        case .Q(const e) {
            take(std::move(k))
            return e.seven()
        }
        default { return -1 }
    }
}

fn one_that_ends(@inout j: Job) -> i64 {
    match j.h {
        case .R(const e) {
            j.wipe()
            return e.eight()
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'e' is read after a change to 'j.h', which it was matched in
        }
        default { return -1 }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
