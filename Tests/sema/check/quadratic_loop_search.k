// OPT006W under -Wquadratic-loop: a linear search, in a loop, of a list, a
// slice or a string that outlives the iteration. Silent: a set or a map, a
// container of the iteration, a fixed size, a walked pointer, a user's own
// member, and a loop around a closure.

static table: [i32] = []
const kinds: [i32] = [1, 2, 3]

struct Node {
    var items: [i32]
    var next:  *Node?
}

class Bag {
    var n: i32 = 0

    fn contains(const self, x: i32) -> bool {
        return x == self.n
    }
}

class Index {
    var items: [i32] = []

    fn missing(const self, xs: [i32]) -> i32 {
        var n = 0
        for x in xs {
            if !(x in self.items) {
                n += 1
            }
        }

        return n
    }
}

fn members(xs: [i32], ys: [i32]) -> i32 {
    var n = 0
    for x in ys {
        if x in xs {
            n += 1
        }

        if xs.contains(x) {
            n += 1
        }

        var a? = xs.index_of(x)
        var b? = xs.last_index_of(x)
        if x in table {
            n += 1
        }
    }

    return n
}

fn slices(view: [const i32;], n: i32) -> i32 {
    var hits = 0
    var i = 0
    while i < n {
        if view.contains(i) {
            hits += 1
        }

        ++i
    }

    return hits
}

fn text(s: string, keys: [string]) -> i32 {
    var n = 0
    for k in keys {
        if "a" in s {
            n += 1
        }

        var a? = s.find("b")
        var b? = s.rfind("b")
        n += s.count("c") as i32
        var c? = s.split_once(":")
    }

    return n
}

fn inner_loop_of_a_closure(xs: [i32]) -> i32 {
    var f = fn (n: i32) -> i32 {
        var hits = 0
        for i in 0..n {
            if i in xs {
                hits += 1
            }
        }

        return hits
    }

    return f(3)
}

fn walked(head: *Node?, x: i32) -> i32 {
    var *p? = head
    var n = 0
    while p != null {
        if x in p->items {
            n += 1
        }

        p = p->next
    }

    return n
}

fn of_the_iteration(rows: [[i32]], x: i32) -> i32 {
    var n = 0
    for row in rows {
        if x in row {
            n += 1
        }
    }

    for i in 0..rows.size() {
        var mine: [i32] = []
        mine.push(x)
        if x in mine || x in rows[i] {
            n += 1
        }
    }

    return n
}

fn started_over(ys: [i32]) -> i32 {
    var seen: [i32] = []
    var buf: [i32] = []
    var n = 0
    for y in ys {
        seen = []
        seen.push(y)
        if y in seen {
            n += 1
        }

        buf.clear()
        buf.push(y)
        if y in buf {
            n += 1
        }
    }

    return n
}

fn constant_time(s: {i32}, m: {i32: i32}, ys: [i32]) -> i32 {
    var n = 0
    for y in ys {
        if y in s || y in m {
            n += 1
        }
    }

    return n
}

fn fixed(ys: [i32], xs: [i32]) -> i32 {
    var four: [i32; 4] = [1, 2, 3, 4]
    var n = 0
    for y in ys {
        if y in four || y in [1, 2, 3] || y in kinds {
            n += 1
        }

        if 'a' in "abc" {
            n += 1
        }
    }

    for i in 0..4 {
        if i in xs {
            n += 1
        }
    }

    for var i = 0; i < 4; ++i {
        if i in xs {
            n += 1
        }
    }

    for k in [1, 2] {
        if k in xs {
            n += 1
        }
    }

    return n
}

fn own_member(bag: Bag, ys: [i32], xs: [i32]) -> i32 {
    var n = 0
    for y in ys {
        if bag.contains(y) {
            n += 1
        }
    }

    if 3 in xs {
        n += 1
    }

    return n
}

fn closure_in_a_loop(ys: [i32]) -> i32 {
    var n = 0
    for y in ys {
        var f = fn (v: i32) -> bool { return v in table }
        if f(y) {
            n += 1
        }
    }

    return n
}

struct Owner {
    var bag: Node?
}

fn unwrapped(node: *Node?, o: Owner, ys: [i32]) -> i32 {
    var n = 0
    for y in ys {
        if y in unwrap!(node)->items || y in unwrap!(o.bag).items {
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
// CHECK: quadratic_loop_search.k:28:{{[0-9]+}}: warning [OPT006W]: 'self.items' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:40:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:44:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:48:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:49:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:50:{{[0-9]+}}: warning [OPT006W]: 'table' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:62:{{[0-9]+}}: warning [OPT006W]: 'view' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:75:{{[0-9]+}}: warning [OPT006W]: 's' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:79:{{[0-9]+}}: warning [OPT006W]: 's' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:80:{{[0-9]+}}: warning [OPT006W]: 's' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:81:{{[0-9]+}}: warning [OPT006W]: 's' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:82:{{[0-9]+}}: warning [OPT006W]: 's' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:92:{{[0-9]+}}: warning [OPT006W]: 'xs' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:236:{{[0-9]+}}: warning [OPT006W]: 'unwrap!(node)->items' is searched from the start in every iteration of this loop
// CHECK: quadratic_loop_search.k:236:{{[0-9]+}}: warning [OPT006W]: 'unwrap!(o.bag).items' is searched from the start in every iteration of this loop
