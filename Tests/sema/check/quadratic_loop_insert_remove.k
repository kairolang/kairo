// OPT006W under -Wquadratic-loop: an insert or remove at an index, and a
// '+' that puts text in front, in a loop. Silent: the ends of a list, a set
// or a map, a container of the iteration and a user's own insert.

class Log {
    var n: i32 = 0

    fn insert(self, i: usize, x: i32) {
        self.n += x + i as i32
    }

    fn remove(self, i: usize) {
        self.n -= i as i32
    }
}

fn lists(@inout xs: [i32], n: i32) {
    for i in 0..n {
        xs.insert(0, i)
    }

    for i in 0..n {
        var a = xs.remove(0)
    }

    var j = 0
    while j < n {
        var d = xs.drain(0..1)
        ++j
    }
}

fn text(@inout s: string, n: i32) {
    for i in 0..n {
        s.insert(0, "x")
    }

    for i in 0..n {
        s.remove_range(0..1)
    }

    var out: string = ""
    for i in 0..n {
        out = "x" + out
    }

    var path: string = ""
    loop {
        path = "/" + "a" + path
        if path.size() > 8 {
            break
        }
    }
}

fn ends(@inout xs: [i32], @inout s: {i32}, @inout m: {i32: i32}, @inout log: Log, n: i32) {
    for i in 0..n {
        xs.push(i)
        var last? = xs.pop()
        xs.push(i)
        var gone = xs.swap_remove(0)
        s.insert(i)
        var old? = m.insert(i, i)
        log.insert(0, i)
        log.remove(0)
    }

    for i in 0..n {
        var mine: [i32] = []
        mine.insert(0, i)
        var text: string = ""
        text = "x" + text
    }

    xs.insert(0, n)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -Wquadratic-loop 2>&1 || true; } | %FileCheck %s --implicit-check-not='OPT006W' --implicit-check-not='error ['
// CHECK: quadratic_loop_insert_remove.k:19:{{[0-9]+}}: warning [OPT006W]: every iteration moves the elements of 'xs' behind this position
// CHECK: quadratic_loop_insert_remove.k:23:{{[0-9]+}}: warning [OPT006W]: every iteration moves the elements of 'xs' behind this position
// CHECK: quadratic_loop_insert_remove.k:28:{{[0-9]+}}: warning [OPT006W]: every iteration moves the elements of 'xs' behind this position
// CHECK: quadratic_loop_insert_remove.k:35:{{[0-9]+}}: warning [OPT006W]: every iteration moves the bytes of 's' behind this position
// CHECK: quadratic_loop_insert_remove.k:39:{{[0-9]+}}: warning [OPT006W]: every iteration moves the bytes of 's' behind this position
// CHECK: quadratic_loop_insert_remove.k:44:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 'out' behind the new text
// CHECK: quadratic_loop_insert_remove.k:49:{{[0-9]+}}: warning [OPT006W]: every iteration copies all of 'path' behind the new text
