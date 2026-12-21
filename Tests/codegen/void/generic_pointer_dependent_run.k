// A generic named at `void` from inside a duck generic's body, where the
// call has no instance of its own until the outer one is made: a free
// function, a method through a pointer and a duck method, each taking
// `unsafe *T`, with a written `*void` as the argument.

fn <T> is_null(p: unsafe *T) -> bool {
    return p == &null
}

class Archive {
    pub var seen: i32 = 0
    fn Archive(self) { }
    fn <T> note_null(self, p: unsafe *T) {
        if p == &null {
            self.seen += 1
        }
    }

    fn <T: type> duck_null(self, p: unsafe *T) {
        if p == &null {
            self.seen += 10
        }
    }
}

struct Slots {
    var a: unsafe *void
    var b: unsafe *void
}

fn <D: type> visit(ar: *Archive, n: *D) {
    ar->note_null<void>(n->a)
    ar->duck_null<void>(n->b)
    if is_null<void>(n->a) {
        ar->seen += 100
    }
}

fn main() -> i32 {
    var ar  = Archive()
    var s   = Slots { a: &null, b: &null }
    var *pa = &ar
    visit(pa, &s)
    if ar.seen != 111 {
        return 1
    }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
