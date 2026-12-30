// mono_reached/unoptimized.k -- exit 16
// Without optimization a unit lists the instances it names itself. ub calls
// `outer<i32>`, whose body only ua compiles: what that body reaches (`inner`,
// `leaf` and the two `Wrap`s) gets no line in ub. An optimized ub compiles the
// body again to inline it, so there each of the five has its line.
import ua
import ub
fn main() -> i32 {
    return ua::use_a() + ub::use_b()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -O0 --print-ir 2>&1 || true; } > %t.ir
// RUN: awk '/CODEGEN C\+\+: .*mono_reached\/ub\.k/{p=1;next} /CODEGEN C\+\+:/{p=0} p' %t.ir | grep -E '^(extern )?template[ (s].*gen::(Wrap|outer|inner|leaf)<' | %FileCheck %s --check-prefix=UB --implicit-check-not=template
// UB: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::outer<signed int>)
// RUN: grep -cE '^template[ (s].*gen::(Wrap|outer|inner|leaf)<' %t.ir | %FileCheck %s --check-prefix=DEFS
// DEFS: {{^5$}}
// RUN: { %kairo %s -O1 --print-ir 2>&1 || true; } | grep -cE '^extern template[ (s].*gen::(Wrap|outer|inner|leaf)<' | %FileCheck %s --check-prefix=OPT
// OPT: {{^5$}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 16

// One definition for the whole build: ua's object has all five, ub's none.
// REQUIRES: llvm-nm
// RUN: %nm --defined-only -C %t.d/ua.o | %FileCheck %s --check-prefix=UAO
// UAO-DAG: gen::outer<int>(
// UAO-DAG: gen::inner<gen::Wrap<int>>(
// UAO-DAG: gen::leaf<gen::Wrap<gen::Wrap<int>>>(
// UAO-DAG: {{[TWV]}} gen::Wrap<int>::
// UAO-DAG: {{[TWV]}} gen::Wrap<gen::Wrap<int>>::
// RUN: %nm --defined-only -C %t.d/ub.o | %FileCheck %s --check-prefix=UBO --implicit-check-not=gen::
// UBO: ub::use_b()
// RUN: rm -f %t.exe
// RUN: %kairo %s -O1 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 16
