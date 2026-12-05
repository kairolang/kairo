class R {
    var n: i32 = 0
    fn R(self) { }
    fn a(self) {
        undeclared_thing(self.n)
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A file Sema reported an error against: its field initializer is never
// lowered, so no emitter may read the TU. Every dump that runs after Sema
// reports the error and exits 1 instead of reaching the unlowered field (an
// I003E abort). --print-cxx skips this TU, as codegen does, and still dumps
// the builtin library's TUs, which do not import it.
//
// RUN: { %kairo %s --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --implicit-check-not=I003E
// RUN: { %kairo %s --type-check-only --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --implicit-check-not=I003E
// CXX-NOT: CXX PREAMBLE {{.*}}dump_after_sema_error.k
// CXX: dump_after_sema_error.k:5:9: error [R020E]: use of undeclared identifier 'undeclared_thing'
// CXX-NOT: CXX PREAMBLE {{.*}}dump_after_sema_error.k
//
// RUN: %kairo %s --print-cxx > /dev/null 2>&1; test $? -eq 1
//
// The other dumps that run after Sema, on the same file.
// RUN: { %kairo %s --type-check-only --print-emit-plan 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not=I003E
// RUN: { %kairo %s --type-check-only --print-lowered 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not=I003E
// RUN: { %kairo %s --type-check-only --print-panic-sets 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not=I003E
// RUN: rm -rf %t.h
// RUN: { %kairo %s --type-check-only --emit-headers %t.h 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not=I003E
// ERR: dump_after_sema_error.k:5:9: error [R020E]: use of undeclared identifier 'undeclared_thing'
