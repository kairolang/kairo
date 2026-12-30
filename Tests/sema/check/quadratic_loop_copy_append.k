// OPT006W under -Wquadratic-loop: an f-string or a '.copy()' that copies the
// string it assigns, in a loop. Silent: '+=', 's = s + x' (it appends in place), a
// string of the iteration and a hole that only reads the string.

class Report {
    var out: string = ""

    fn add(self, rows: [i32]) {
        for r in rows {
            self.out = f"{self.out}{r};"
        }
    }
}

fn grows(words: [string]) -> string {
    var s: string = ""
    for w in words {
        s = f"{s} {w}"
    }

    var t: string = ""
    for w in words {
        t = f"<{t}>"
    }

    var u: string = ""
    for w in words {
        u = "> " + f"{u}"
    }

    return s + t + u
}

fn in_place(words: [string], other: string) -> string {
    var s: string = ""
    var n: string = ""
    for w in words {
        s += w
        s = s + w
        s = s + "a" + "b"
        n = f"{other}{w}"
        s = f"{n}{s.size()}"

        var mine: string = ""
        mine = f"{mine}{w}"
    }

    var once = f"{s}!"
    once = f"{once}?"
    return once
}

fn started_over(words: [string]) -> string {
    var line: string = ""
    for w in words {
        line = ""
        line = f"{line}{w}"
    }

    return line
}

fn copied(words: [string], other: string) -> string {
    var s: string = ""
    var t: string = ""
    for w in words {
        s = s.copy() + w
        t = other.copy() + w
    }

    return s + t
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -Wquadratic-loop 2>&1 || true; } | %FileCheck %s --implicit-check-not='OPT006W' --implicit-check-not='error ['
// CHECK: quadratic_loop_copy_append.k:10:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 'self.out' into a new string
// CHECK: quadratic_loop_copy_append.k:18:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 's' into a new string
// CHECK: quadratic_loop_copy_append.k:23:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 't' into a new string
// CHECK: quadratic_loop_copy_append.k:28:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 'u' into a new string
// CHECK: quadratic_loop_copy_append.k:67:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 's' into a new string
