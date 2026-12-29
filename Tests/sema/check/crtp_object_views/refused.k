// `hold<P>` holds a `K<P>` that no P contains, in a branch that only a file which
// sees ext.k knows to be taken. user.k, which makes the instance, does; cast.k,
// whose cast makes the object an error, does not. The answer is user.k's with
// either file first, with either one long, and with any number of threads
import self::ahead
import self::cast

fn main() -> i32 {
    return ahead::ahead() + cast::five()
}

// --- lit wiring -----------------------------------------------------------

// RUN: rm -rf %t.d && mkdir -p %t.d/user %t.d/cast && cp %S/*.k %t.d/user && cp %S/*.k %t.d/cast
// RUN: awk '/^pub fn/ && !d { d = 1; for (i = 0; i < 40; i++) print "fn step" i "(a: i32) -> i32 {\n    return a * " i "\n}\n" } { print }' %S/user.k > %t.d/user/user.k
// RUN: awk '/^pub fn/ && !d { d = 1; for (i = 0; i < 40; i++) print "fn step" i "(a: i32) -> i32 {\n    return a * " i "\n}\n" } { print }' %S/cast.k > %t.d/cast/cast.k
// RUN: for t in 1 2 10; do for f in %s %S/accepted.k %t.d/user/refused.k %t.d/cast/refused.k; do { %kairo $f --type-check-only --threads $t 2>&1 || true; } > %t.d/out; %FileCheck %s --implicit-check-not='error [' < %t.d/out || exit 1; done; done
// CHECK: user.k:{{[0-9]+}}:12: error [SC001E]: in 'hold<P>', variable 'k' holds a 'K<P>' by value, and no 'P' contains this 'K<P>'
// CHECK-NEXT: gen.k:9:13: note [I900N]: hold the whole object, or a pointer to this part of one
// CHECK-NEXT: cast.k:{{[0-9]+}}:12: note [I900N]: '*K<X>' is cast to '*X' here, which takes every 'K<P>' for part of a 'P'

// The cast and the instance in one file
// RUN: for t in 1 2 10; do { %kairo %S/together.k --type-check-only --threads $t 2>&1 || true; } > %t.d/out; %FileCheck %s --check-prefix=SAME --implicit-check-not='error [' < %t.d/out || exit 1; done
// SAME: same.k:12:30: error [SC001E]: in 'hold<P>', variable 'k' holds a 'K<P>' by value, and no 'P' contains this 'K<P>'
// SAME-NEXT: gen.k:9:13: note [I900N]: hold the whole object, or a pointer to this part of one
// SAME-NEXT: same.k:7:12: note [I900N]: '*K<X>' is cast to '*X' here, which takes every 'K<P>' for part of a 'P'
