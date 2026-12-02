// `@create T { field: value }` builds one object, so a T with a destructor
// is destroyed once, by its `@destroy`. The initializer is built in the
// allocated block itself: no temporary is moved from, so no moved-from
// temporary's `op finally` runs as well, and `dropped` is 1.

static dropped: i32 = 0

struct Counted {
    pub var v: i32
    fn op finally(self) { dropped = dropped + 1 }
}

fn main() -> i32 {
    var *c = @create Counted { v: 7 }
    var v = c->v
    @destroy c
    if v != 7 { return 10 }
    return dropped
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 1
