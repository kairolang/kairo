// A record whose iteration `op in` gives C++ code its `begin()` / `end()`
// keeps its own `begin` / `end` methods, and C++ sees them as `_begin` /
// `_end`. A public one (a class's method is public unless marked) is warned
// about, with fix-its to make it private or to rename it; a private one, a record whose `op in` is containment, one
// with no `op in`, and an extension's member (C++ sees it apart) are not.

class Pair {
    pub fn op in (self) -> yield i32 { yield 1 }
    pub fn begin(self) -> i32 { return 1 }
    pub fn end(const self) -> i32 { return 2 }
}

class Open {
    fn op in (const self) -> yield i32 { yield 1 }
    fn end(const self) -> i32 { return 2 }
}

class Quiet {
    pub fn op in (self) -> yield i32 { yield 1 }
    priv fn begin(self) -> i32 { return 1 }
    pub fn first(self) -> i32 { return self.begin() }
}

class Contains {
    pub fn op in (const self, x: i32) -> bool { return x == 1 }
    pub fn begin(self) -> i32 { return 1 }
}

class NoIter {
    pub fn begin(self) -> i32 { return 1 }
}

class Ext {
    pub fn op in (self) -> yield i32 { yield 1 }
}

extend Ext {
    pub fn begin(self) -> i32 { return 1 }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK: op_in_cxx_begin_renamed.k:9:12: warning [SC001W]: 'begin' is exported to C++ as '_begin': this type's 'op in' gives C++ code its 'begin()' and 'end()'
// CHECK: op_in_cxx_begin_renamed.k:10:12: warning [SC001W]: 'end' is exported to C++ as '_end': this type's 'op in' gives C++ code its 'begin()' and 'end()'
// CHECK: op_in_cxx_begin_renamed.k:15:8: warning [SC001W]: 'end' is exported to C++ as '_end': this type's 'op in' gives C++ code its 'begin()' and 'end()'
