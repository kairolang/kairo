// RUN: not %kairo --type-check-only %s 2>&1 | %FileCheck %s

// Each Grow asks for the conformance of a larger one, without end

interface Added { fn sum(const self) -> i32 }

interface Walk {
    type Item impl Added
    fn kids(const self) -> i32
}

class <T> Kids {
    pub fn Kids(self) { }
}

extend <T> Kids<T> impl Added requires T impl Walk {
    pub fn sum(const self) -> i32 { return 5 }
}

// CHECK: conformance_depth.k:[[#@LINE+2]]:1: error [SC160E]: conformance depth exceeds 256: whether 'Grow<i32>' implements 'Walk' is decided by whether 'Grow<Kids<i32>>' does, and so on without end
// CHECK: note [I900N]: the limit is twice --cmax-generic-depth
class <T> Grow {
    pub type Item = Kids<Grow<Kids<T>>>
    pub fn Grow(self) { }
    pub fn kids(const self) -> i32 { return 4 }
}

fn <T> walk(const s: T) -> i32 requires T impl Walk { return s.kids() }

fn main() -> i32 { return walk(Grow<i32>()) }
