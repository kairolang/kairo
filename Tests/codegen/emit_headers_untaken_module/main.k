// A module whose declarations all sit in an untaken `eval if` has no header,
// and the header of a module that imports it does not include one: it compiles
// as the only include of a C++ file.
import self::gone

pub fn g() -> i32 {
    eval if defined!(__NO_SUCH_TARGET__) {
        return gone::f()
    }

    return 2
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: test -z "$(find %t.d/h -name 'gone*')"
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/main.hh
// RUN: printf '#include "main.hh"\nint f() { return main_::g(); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../../Lib %t.d/use.cc

// HDR-NOT: gone
// HDR: signed int g()
// HDR-NOT: gone
