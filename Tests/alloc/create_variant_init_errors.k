// `@create E::V { f: v }` checks its initializer as `E::V { f: v }` does: a
// missing or unknown payload field is reported on the initializer, and a
// move-only local handed to a field is moved. With SCOPE, a variant path
// stays a value everywhere else: as an ordinary generic argument, and as
// the type of a construction `@create` builds.

import std::io::println

class Tok {
    pub var n: i64
    fn Tok(self, n: i64) { self.n = n }
    @move fn Tok(self, other: Self) = default
}

enum Node {
    Number { v: i64 },
    Name { s: string },
}

enum Held {
    Empty { v: i64 },
    Owned { t: Tok },
}

class <T> Wrap {
    pub var x: i64
    fn Wrap(self, x: i64) { self.x = x }
}

fn main() -> i32 {
    eval if defined!(SCOPE) {
        var w: Wrap<Node::Number> = Wrap<Node::Number>(1)
        var *p = @create Wrap<Node::Number>(2)
    } else {
        var *a = @create Node::Number { w: 4 }
        var tok = Tok(1)
        var *h = @create Held::Owned { t: tok }
        println(f"{tok.n}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --type-check-only -D SCOPE %s 2>&1 || true; } | %FileCheck %s --check-prefix=SCOPE
// CHECK-NOT: SC192E
// CHECK: create_variant_init_errors.k:35:26: error [SC131E]: 'Node::Number' is missing field 'v'
// CHECK: create_variant_init_errors.k:35:41: error [SC040E]: 'Node::Number' has no field named 'w'
// CHECK: create_variant_init_errors.k:38:20: error [SC052E]: 'tok' is used after being moved
// SCOPE: create_variant_init_errors.k:32:27: error [SC192E]: {{.*}}'Number' is a variant of an enum with payloads, not a constant
// SCOPE: create_variant_init_errors.k:32:48: error [SC192E]: {{.*}}'Number' is a variant of an enum with payloads, not a constant
// SCOPE: create_variant_init_errors.k:33:37: error [SC192E]: {{.*}}'Number' is a variant of an enum with payloads, not a constant
