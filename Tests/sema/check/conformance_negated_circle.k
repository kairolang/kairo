// RUN: not %kairo --type-check-only %s 2>&1 | %FileCheck %s

// A clause that asks that a conformance does not hold, and through it decides
// that very conformance, has no answer

interface Added { fn sum(const self) -> i32 }
interface Never { fn never(const self) -> i32 }

interface Walk {
    type Item impl Added
    fn kids(const self) -> i32
}

class <T> Kids {
    pub fn Kids(self) { }
}

// CHECK: conformance_negated_circle.k:[[#@LINE+1]]:40: error [SC001E]: this test contradicts itself: 'Tree' would implement 'Walk' only if it did not
extend <T> Kids<T> impl Added requires !(T impl Walk) {
    pub fn sum(const self) -> i32 { return 5 }
}

// CHECK: conformance_negated_circle.k:[[#@LINE+1]]:1: note [I900N]: whether 'Tree' implements 'Walk' is decided by this test
class Tree {
    pub type Item = Kids<Tree>
    pub fn Tree(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

// a negated bound outside any circle is a plain test
// CHECK-NOT: error
extend <T> Kids<T> requires !(T impl Never) {
    pub fn plain(const self) -> i32 { return 1 }
}

fn <T> walk(const s: T) -> i32 requires T impl Walk { return s.kids() }

fn main() -> i32 { return walk(Tree()) + Kids<i32>().plain() }
