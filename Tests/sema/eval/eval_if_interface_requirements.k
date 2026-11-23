// An `eval if` in an interface body decides which requirements the
// interface has: a taken branch's `fn` and `type` are requirements like
// any other, and an untaken branch's are none. That holds whether the
// condition folds before names are resolved or reads a type fact and is
// decided once types are, for a derived interface, for a requirement both
// branches declare with different signatures, and for a generic body
// bounded by the interface, which sees only the taken branch's members.

interface Named {
    fn id(self) -> i32
    eval if true {
        fn name(self) -> i32
    }
}

class MissesName impl Named {
    fn id(self) -> i32 { return 1 }
}

interface Wide {
    eval if sizeof(i64) == 8 {
        fn wide(self) -> i32
    } else {
        fn narrow(self) -> i32
    }
}

class MissesWide impl Wide {
    fn narrow(self) -> i32 { return 0 }
}

interface Picky {
    fn id(self) -> i32
    eval if false {
        fn gone(self) -> i32
    } else {
        fn kept(self) -> i32
    }
}

class MissesKept impl Picky {
    fn id(self) -> i32 { return 1 }
}

fn <T impl Picky> call_gone(x: T) -> i32 { return x.gone() }

interface Base {
    eval if true {
        fn base(self) -> i32
    }
}

interface Derived derives Base {
    fn own(self) -> i32
}

class MissesBase impl Derived {
    fn own(self) -> i32 { return 0 }
}

interface Seq {
    eval if true {
        type Item
    }
    fn len(self) -> i32
}

class MissesItem impl Seq {
    fn len(self) -> i32 { return 0 }
}

interface Width {
    eval if sizeof(i64) == 8 {
        fn get(self) -> i64
    } else {
        fn get(self) -> i32
    }
}

class UntakenSignature impl Width {
    fn get(self) -> i32 { return 0 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_interface_requirements.k:16:23: error [SC162E]: 'MissesName' declares 'impl Named' but does not conform to it: it has no 'name' with the requirement's signature
// CHECK: eval_if_interface_requirements.k:12:9: note [I900N]: 'name' is required here
// CHECK: eval_if_interface_requirements.k:28:23: error [SC162E]: 'MissesWide' declares 'impl Wide' but does not conform to it: it has no 'wide' with the requirement's signature
// CHECK: eval_if_interface_requirements.k:22:9: note [I900N]: 'wide' is required here
// CHECK: eval_if_interface_requirements.k:41:23: error [SC162E]: 'MissesKept' declares 'impl Picky' but does not conform to it: it has no 'kept' with the requirement's signature
// CHECK: eval_if_interface_requirements.k:37:9: note [I900N]: 'kept' is required here
// CHECK: eval_if_interface_requirements.k:45:53: error [R025E]: no member named 'gone' in the bounds of 'T'
// CHECK: eval_if_interface_requirements.k:57:23: error [SC162E]: 'MissesBase' declares 'impl Derived' but does not conform to it: it has no 'base' with the requirement's signature
// CHECK: eval_if_interface_requirements.k:49:9: note [I900N]: 'base' is required here, by 'Base', which 'Derived' derives
// CHECK: eval_if_interface_requirements.k:68:23: error [SC161E]: 'MissesItem' does not conform to 'Seq': it declares no associated type 'Item'
// CHECK: eval_if_interface_requirements.k:63:9: note [I900N]: 'Item' is required here
// CHECK: eval_if_interface_requirements.k:80:29: error [SC162E]: 'UntakenSignature' declares 'impl Width' but does not conform to it: it has no 'get' with the requirement's signature
// CHECK: eval_if_interface_requirements.k:74:9: note [I900N]: 'get' is required here
// CHECK: eval_if_interface_requirements.k:81:8: note [I900N]: 'get' is declared here, with a signature other than the requirement's
