// OPT006W under -Wquadratic-loop: a site in a block that leaves the loop runs
// once in it, so only a loop around that one repeats it. A 'continue' in the
// block, or a 'break' out of a loop of fixed length, leaves nothing. Silent
// too: the removal of a list's last element, which moves no other.

fn once(@inout xs: [i32], const ys: [i32], x: i32) -> bool {
    for var i: usize = 0; i < xs.size(); ++i {
        if xs[i] == x {
            xs.remove(i)
            break
        }
    }

    for y in ys {
        if y == x {
            return y in xs
        }
    }

    for y in ys {
        for i in 0..x {
            if y == i {
                var hit = y in xs
                return hit
            }
        }
    }

    return false
}

fn around(@inout xs: [i32], const ys: [i32], const zs: [i32], n: i32) -> bool {
    for y in ys {
        for var i: usize = 0; i < xs.size(); ++i {
            if xs[i] == y {
                xs.remove(i)
                break
            }
        }
    }

    for y in ys {
        for i in 0..n {
            if y == i {
                var hit = y in zs
                if hit {
                    break
                }

                return false
            }
        }
    }

    return true
}

fn again(const xs: [i32], const ys: [i32], n: i32) -> i32 {
    var hits = 0
    var i    = 0
    while i < n {
        ++i
        if i > 2 {
            var hit = i in xs
            if hit {
                continue
            }

            return i
        }
    }

    for k in 0..n {
        for j in 0..4 {
            if k == j {
                var hit = k in xs
                hits += if (hit) => 1 else => 0
                break
            }
        }
    }

    for k in 0..n {
        if k > 2 {
            for y in ys {
                var hit = y in xs
                hits += if (hit) => 1 else => 0
            }

            return hits
        }
    }

    return hits
}

fn last(@inout work: [i32], @inout rest: [i32]) -> i32 {
    var sum = 0
    while !work.is_empty() {
        sum += work.remove(work.size() - 1)
    }

    while !work.is_empty() {
        sum += rest.remove(work.size() - 1)
        work.clear()
    }

    return sum
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -Wquadratic-loop 2>&1 || true; } | %FileCheck %s --implicit-check-not='OPT006W' --implicit-check-not='error ['
// CHECK: quadratic_loop_left.k:36:{{[0-9]+}}: warning [OPT006W]: every iteration moves the elements of 'xs' behind this position
// CHECK: quadratic_loop_left.k:33:{{[0-9]+}}: note [OPT006N]
// CHECK: quadratic_loop_left.k:45:{{[0-9]+}}: warning [OPT006W]: 'zs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_left.k:42:{{[0-9]+}}: note [OPT006N]
// CHECK: quadratic_loop_left.k:64:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_left.k:76:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_left.k:73:{{[0-9]+}}: note [OPT006N]
// CHECK: quadratic_loop_left.k:86:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_left.k:104:{{[0-9]+}}: warning [OPT006W]: every iteration moves the elements of 'rest' behind this position
