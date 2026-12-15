// `@create unsafe T(x)` and `@cxx::new unsafe T(x)` select T's constructor
// as a direct `unsafe T(x)` does: the prefix is written on the
// construction. Without it a lone unsafe constructor is SC467E, and the
// fix-it writes the prefix on the construction. A prefix in front of the
// allocation is the allocation's: T's call is only inside unsafe context
// there, so a lone unsafe constructor is reached, and a pair gives the safe
// one with SC469W, whose fix-it writes the prefix on the construction. An
// initializer under the prefix is typed as a direct `unsafe T { f: v }`.

class Lone {
    pub var v: i32 = 0
    pub fn Lone(self, x: i32) unsafe {
        self.v = x
    }
}

class Box {
    pub var v: i32 = 0
    pub fn Box(self, x: i32) {
        self.v = x
    }

    pub fn Box(self, x: i32) unsafe {
        self.v = x + 100
    }
}

struct P {
    pub var a: i32
}

enum E {
    V { a: i32 },
    W,
}

fn main() -> i32 {
    var *a = @create Lone(1)
    @destroy a
    var *b = @create unsafe Lone(2)
    @destroy b
    var *c = unsafe @create Lone(3)
    @destroy c
    var *d = @create unsafe Box(4)
    @destroy d
    var *e = unsafe @create Box(5)
    @destroy e
    unsafe {
        var *f = @create Box(6)
        @destroy f
    }

    var *g = @create unsafe P { a: 7 }
    @destroy g
    var *h = @create unsafe E::V { a: 8 }
    @destroy h
    var unsafe *i = @cxx::new Lone(9)
    var unsafe *j = @cxx::new unsafe Lone(10)
    var unsafe *k = @cxx::new unsafe Box(11)
    var unsafe *l = unsafe @cxx::new Box(12)
    unsafe {
        @cxx::delete i
        @cxx::delete j
        @cxx::delete k
        @cxx::delete l
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: unsafe_ctor_create.k:38:22: error [SC467E]: 'Lone' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create.k":{38:22-38:22}:"unsafe "
// CHECK-NEXT: unsafe_ctor_create.k:12:9: note [SC467N]: declared 'unsafe' here
// CHECK: unsafe_ctor_create.k:46:29: warning [SC469W]: 'Box' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create.k":{46:29-46:29}:"unsafe "
// CHECK-NEXT: unsafe_ctor_create.k:23:9: note [SC469N]: the unsafe overload is declared here
// CHECK: unsafe_ctor_create.k:49:26: warning [SC469W]: 'Box' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create.k":{49:26-49:26}:"unsafe "
// CHECK-NEXT: unsafe_ctor_create.k:23:9: note [SC469N]: the unsafe overload is declared here
// CHECK: unsafe_ctor_create.k:57:31: error [SC467E]: 'Lone' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create.k":{57:31-57:31}:"unsafe "
// CHECK-NEXT: unsafe_ctor_create.k:12:9: note [SC467N]: declared 'unsafe' here
// CHECK: unsafe_ctor_create.k:60:38: warning [SC469W]: 'Box' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create.k":{60:38-60:38}:"unsafe "
// CHECK-NEXT: unsafe_ctor_create.k:23:9: note [SC469N]: the unsafe overload is declared here
