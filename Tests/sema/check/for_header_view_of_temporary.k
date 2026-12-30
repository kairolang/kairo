// The variable of a C-style `for` may point into a temporary of its own
// initializer, which lives until the loop ends. Kept past the loop, the
// pointer is an error.

class Owner {
    var n: i32

    fn Owner(self, n: i32) {
        self.n = n
    }

    fn at(self) -> *i32 {
        return &self.n
    }

    fn op finally(self) { }
}

fn in_loop() -> i32 {
    var sum = 0
    for var p = Owner(4).at(); *p > 0; *p -= 1 {
        var q = p
        sum += *q
    }

    return sum
}

fn past_loop() -> i32 {
    var other: i32 = 1
    var kept       = &other
    for var p = Owner(4).at(); *p > 0; *p -= 1 {
        kept = p
        // CHECK: for_header_view_of_temporary.k:[[#@LINE-1]]:{{[0-9]+}}: error [SC484E]: a pointer that borrows a temporary {{.*}}, but it is destroyed when the loop ends
    }

    return *kept
}

fn main() -> i32 {
    return in_loop() + past_loop()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
