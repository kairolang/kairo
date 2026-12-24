// rule: templates whose constraints differ are two overloads, and so are two
// that list the same constraints of one kind in another order.
// EXPECT-CLEAN

interface Loud  { fn shout(const self) -> i32 }
interface Quiet { fn hush(const self) -> i32 }

fn <T> g(x: T) -> i32 requires sizeof T == 4 { return 1 }
fn <T> g(x: T) -> i32 requires sizeof T == 8 { return 2 }

fn <T> h(x: T) -> i32 requires T impl Loud && T impl Quiet { return 1 }
fn <T> h(x: T) -> i32 requires T impl Quiet && T impl Loud { return 2 }

// --- lit wiring -----------------------------------------------------------
// PARITY CASE. The .cpp beside this file is the ORACLE: kairo and clang reach
// the same verdict. Message text is not compared.
//
// RUN: %parity %s
// REQUIRES: clang
