// Constructors that tie for an inferred record are ordered as generic
// functions are: the more specialized parameter wins.
class <T> Ref {
    pub var kind: i32
    pub fn Ref(self, a: T) {
        self.kind = 1
    }

    pub fn Ref(self, a: *T) {
        self.kind = 2
    }
}

fn <T> pick(a: T) -> i32 {
    return 1
}

fn <T> pick(a: *T) -> i32 {
    return 2
}

fn main() -> i32 {
    var i           = 4
    var p: Ref<i32> = Ref(&i)
    var v: Ref<i32> = Ref(i)
    return p.kind * 10 + v.kind + pick(&i) * 100 + pick(i) * 40 - 200 // 20 + 1 + 200 + 40 - 200
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 61
