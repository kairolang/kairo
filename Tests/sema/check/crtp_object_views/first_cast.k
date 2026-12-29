// Two files cast a `*K<X>` down. The note names the cast of the file that comes
// first, two.k, also when one.k is read before held.k is done
import self::held::{
    Q,
    read,
}
import self::one
import self::two

fn main() -> i32 {
    var q = Q()
    return one::one<Q>(&q)->q + two::two<Q>(&q)->q + read()
}

// --- lit wiring -----------------------------------------------------------

// RUN: rm -rf %t.d && mkdir -p %t.d && cp %S/*.k %t.d
// RUN: awk '/^pub fn/ && !d { d = 1; for (i = 0; i < 400; i++) print "fn step" i "(a: i32) -> i32 {\n    return a * " i "\n}\n" } { print }' %S/held.k > %t.d/held.k
// RUN: for t in 1 2 10; do for f in %s %t.d/first_cast.k; do { %kairo $f --type-check-only --threads $t 2>&1 || true; } > %t.d/out; %FileCheck %s --implicit-check-not='error [' < %t.d/out || exit 1; done; done
// CHECK: held.k:{{[0-9]+}}:9: error [SC001E]: variable 'k' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-NEXT: two.k:4:12: note [I900N]: '*K<X>' is cast to '*X' here, which takes every 'K<Q>' for part of a 'Q'
