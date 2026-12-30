// OPT006W under -Wquadratic-loop on a C++ container: a loop over it inside a
// loop over the same one. Silent: a search in one, and two containers.

ffi "c++" import "vector"

fn pairs(v: cxx::std::vector<i32>, w: cxx::std::vector<i32>) -> i32 {
    var n = 0
    for a in v {
        for b in v {
            n += a * b
        }

        for b in w {
            n += a * b
        }
    }

    for var i: usize = 0; i < v.size(); ++i {
        for var j: usize = 0; j < v.size(); ++j {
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
// CHECK: quadratic_loop_cxx.k:9:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'v' inside a loop over 'v'
// CHECK: quadratic_loop_cxx.k:19:{{[0-9]+}}: warning [OPT006W]: this loop runs over 'v' inside a loop over 'v'
