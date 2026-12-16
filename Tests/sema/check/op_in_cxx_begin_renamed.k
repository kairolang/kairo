// An `op in` record's own `begin` / `end` are `_begin` / `_end` to C++. One C++
// sees as public warns, with fix-its (make it private, or rename it): `pub`,
// or unmarked under -fdefault-visibility=pub (Open; unmarked is `priv` here).
// None for `priv`, a containment `op in`, no `op in`, or an extension's
// member (C++ sees it apart). Calls of a renamed one: kcc_range_for_op_in.k.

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
// RUN: { %kairo %s --type-check-only -fdefault-visibility=pub 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,PUB --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK: op_in_cxx_begin_renamed.k:9:12: warning [SC001W]: 'begin' is exported to C++ as '_begin': this type's 'op in' gives C++ code its 'begin()' and 'end()'
// CHECK-NEXT: fix-it:{{.*}}:{9:5-9:8}:"priv"
// CHECK-NEXT: op_in_cxx_begin_renamed.k:9:12: note [SC001N]: or rename 'begin'
// CHECK-NEXT: fix-it:{{.*}}:{9:12-9:17}:"_begin"
// CHECK: op_in_cxx_begin_renamed.k:10:12: warning [SC001W]: 'end' is exported to C++ as '_end': this type's 'op in' gives C++ code its 'begin()' and 'end()'
// PUB: op_in_cxx_begin_renamed.k:15:8: warning [SC001W]: 'end' is exported to C++ as '_end': this type's 'op in' gives C++ code its 'begin()' and 'end()'
// PUB-NEXT: fix-it:{{.*}}:{15:5-15:5}:"priv "
