// The `K<P>` of gen_else.k and gen_not.k is in a branch that `hold<P>` does not
// take: P is Named through ext.k. cast.k does not see ext.k, and the program is
// right all the same, whichever file comes first and however long user.k is
import self::cast
import self::user

fn main() -> i32 {
    return user::use() + cast::five()
}

// --- lit wiring -----------------------------------------------------------

// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: for g in else not; do mkdir %t.d/$g %t.d/$g-long; cp %S/*.k %t.d/$g; cp %S/gen_$g.k %t.d/$g/gen.k; cp %t.d/$g/*.k %t.d/$g-long; awk '/^pub fn/ && !d { d = 1; for (i = 0; i < 40; i++) print "fn step" i "(a: i32) -> i32 {\n    return a * " i "\n}\n" } { print }' %S/user.k > %t.d/$g-long/user.k; done
// RUN: for t in 1 2 10; do for g in else not else-long not-long; do for f in accepted refused together; do %kairo %t.d/$g/$f.k --type-check-only --threads $t > %t.d/out 2>&1 || exit 1; test ! -s %t.d/out || exit 1; done; done; done
