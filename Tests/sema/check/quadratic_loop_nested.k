// OPT006W under -Wquadratic-loop: a loop over a container inside a loop over
// the same one, on the inner loop, whatever type the container has. Silent: two containers, a container of the
// outer iteration, and a container the outer loop replaces.

class Table {
    var rows: [i32] = []

    fn pairs(const self) -> i32 {
        var n = 0
        for a in self.rows {
            if a > 0 {
                for b in self.rows {
                    n += a * b
                }
            }
        }

        return n
    }
}

fn elements(xs: [i32]) -> i32 {
    var n = 0
    for a in xs {
        for b in xs {
            n += a * b
        }
    }

    return n
}

fn triangle(xs: [i32]) -> i32 {
    var n = 0
    for i in 0..xs.size() {
        for j in i + 1..xs.size() {
            n += xs[i] * xs[j]
        }
    }

    return n
}

fn counted(xs: [i32]) -> i32 {
    var n = 0
    for var i: usize = 0; i < xs.size(); ++i {
        for var j: usize = 0; j < xs.size(); ++j {
            n += xs[i] * xs[j]
        }
    }

    return n
}

fn conditions(xs: [i32]) -> i32 {
    var n = 0
    var i: usize = 0
    while i < xs.size() {
        var j: usize = 0
        while j < xs.size() {
            n += xs[i] * xs[j]
            ++j
        }

        ++i
    }

    return n
}

fn two(xs: [i32], ys: [i32], grid: [[i32]]) -> i32 {
    var n = 0
    for a in xs {
        for b in ys {
            n += a * b
        }
    }

    for row in grid {
        for c in row {
            n += c
        }
    }

    for a in xs {
        var mine: [i32] = [a]
        for b in mine {
            n += b
        }
    }

    for i in 0..4 {
        for b in xs {
            n += b
        }
    }

    return n
}

fn replaced(start: [i32], n: usize) -> i32 {
    var work: [i32] = []
    var total = 0
    for var i: usize = 0; i < work.size() + n; ++i {
        work = start.to_vec()
        for a in work {
            total += a
        }
    }

    var i: usize = 0
    while i < work.size() {
        work = start.to_vec()
        for a in work {
            total += a
        }

        ++i
    }

    return total
}

class Ring {
    var n: usize = 0

    fn size(const self) -> usize {
        return self.n
    }
}

fn own_type(r: Ring, other: Ring) -> i32 {
    var n = 0
    for i in 0..r.size() {
        for j in 0..r.size() {
            n += 1
        }

        for j in 0..other.size() {
            n += 1
        }
    }

    return n
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -Wquadratic-loop 2>&1 || true; } | %FileCheck %s --implicit-check-not='OPT006W' --implicit-check-not='error ['
// CHECK: quadratic_loop_nested.k:12:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'self.rows' inside a loop over 'self.rows'
// CHECK: quadratic_loop_nested.k:25:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'xs' inside a loop over 'xs'
// CHECK: quadratic_loop_nested.k:36:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'xs' inside a loop over 'xs'
// CHECK: quadratic_loop_nested.k:47:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'xs' inside a loop over 'xs'
// CHECK: quadratic_loop_nested.k:60:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'xs' inside a loop over 'xs'
// CHECK: quadratic_loop_nested.k:135:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'r' inside a loop over 'r'
