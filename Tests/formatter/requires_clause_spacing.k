// RUN: %kfmt --stdout %s | diff -u %S/expected/requires_clause_spacing.k -
// RUN: %kfmt --check %S/expected/requires_clause_spacing.k
//
// One space around the operators of a `requires` or `where` clause, as in any
// other condition.
//
// The text of a clause is kept as it is written until kfmt lays clauses out
// (Extras/Formatter/README, 6.3).
// XFAIL: *

fn <T> same(x: T) requires typeof T   == (i32?)? { }

fn <T> sized(x: T)   requires   sizeof T   ==   4 { }

fn positive(n: i32)   where   n   >   0 { }
