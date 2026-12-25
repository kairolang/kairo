// A new value of a tuple or a struct of pointers, or of an element that is a pointer,
// leaves what the old ones pointed at: a binder matched there reads on.

import std::io::println

enum State { Name { v: string }, Done }

class Job {
    pub var state: State
    pub fn Job(self, const s: string) {
        self.state = State::Name { v: s.copy() }
    }
}

struct Pair {
    pub var a: *Job
    pub var n: i32
    pub var b: *Job? = null
}

fn a_tuple(j: *Job, k: *Job) -> usize {
    var t: (*Job, i32) = (j, 1)
    match t.0->state {
        case .Name(const v) {
            t = (k, 2)
            return v.size() + (t.1 as usize)
        }
        default { return 0 }
    }
}

fn a_struct(j: *Job, k: *Job) -> usize {
    var t = Pair { a: j, n: 1 }
    match t.a->state {
        case .Name(const v) {
            t = Pair { a: k, n: 2, b: j }
            return v.size() + (t.n as usize)
        }
        default { return 0 }
    }
}

fn an_element(j: *Job, k: *Job) -> usize {
    var ts: [Pair] = [Pair { a: j, n: 1 }]
    match ts[0].a->state {
        case .Name(const v) {
            ts[0] = Pair { a: k, n: 2 }
            ts    = []
            return v.size() + ts.size()
        }
        default { return 0 }
    }
}

fn an_element_that_is_one(j: *Job, k: *Job) -> usize {
    var ps: [*Job] = [j, k]
    match ps[0]->state {
        case .Name(const v) {
            ps[0] = k
            return v.size() + ps.size()
        }
        default { return 0 }
    }
}

class Ref {
    priv var p: *Job
    pub fn Ref(self, j: *Job) {
        self.p = j
    }

    pub fn op -> (const self) -> *Job {
        return self.p
    }
}

fn a_class_with_an_arrow(j: *Job, k: *Job) -> usize {
    var r = Ref(j)
    match r->state {
        case .Name(const v) {
            r = Ref(k)
            return v.size()
        }
        default { return 0 }
    }
}

fn main() -> i32 {
    var j = Job("four")
    var k = Job("x")
    println(f"{a_tuple(&j, &k)} {a_struct(&j, &k)}")
    println(f"{an_element(&j, &k)} {an_element_that_is_one(&j, &k)}")
    println(f"{a_class_with_an_arrow(&j, &k)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 6 6
// CHECK-NEXT: 4 6
// CHECK-NEXT: 4
