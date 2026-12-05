// A partial specialization whose pattern never names one of its own
// parameters can never be selected: `U` below cannot be deduced from any
// argument list. C++ rejects such a partial at its declaration ("not
// deducible"), and Kairo's generics follow C++ here (OVERLOAD.md: the
// behaviour is 1:1), so it is an error at the declaration -- not a
// specialization that silently never applies.

pub class <T> Store {
    pub fn kind(const self) -> i32 = 0
}

pub class <P, U> Store<*P> {
// CHECK: partial_spec_undeducible.k:[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: partial specialization of 'Store' never names its generic parameter 'U' in its pattern, so 'U' cannot be deduced
    pub fn kind(const self) -> i32 = 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
