// rule: two function templates of one signature, one return type and one
// constraint are one template, so the second definition is a redefinition.
// EXPECT-ERROR: 6: fn-redefinition

fn <T> g(x: T) -> i32 requires sizeof T == 4 { return 1 }
fn <U> g(x: U) -> i32 requires sizeof U == 4 { return 2 }

// --- lit wiring -----------------------------------------------------------
// PARITY CASE. The .cpp beside this file is the ORACLE: kairo and clang reach
// the same verdict. Message text is not compared.
//
// RUN: %parity %s
// REQUIRES: clang
