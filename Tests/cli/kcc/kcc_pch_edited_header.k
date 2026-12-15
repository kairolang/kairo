// A header edited after its precompiled header was built: clang refuses the
// precompiled header and names both files. The compiler reports it as the
// header changed on disk (I102F), the same event HeaderIndex reports when it
// sees the edit first, instead of as a code-less clang error.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && printf 'int h_value();\n' > h.h && printf 'int f() { return h_value(); }\n' > use.cc
// RUN: cd %t.d && %kcc -x c++-header h.h -o h.pch
// RUN: cd %t.d && printf 'int h_other();\n' >> h.h
// RUN: cd %t.d && { %kcc -fsyntax-only -include-pch h.pch use.cc 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: [CL001E]
// CHECK: {{(fatal|error)}} [I102F]: file '{{.*}}h.h' has been modified since the precompiled header '{{.*}}h.pch' was built; a header changed on disk while it was being compiled, compile again once it stops changing
