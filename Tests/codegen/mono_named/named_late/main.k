// mono_named/named_late/main.k -- exit 20
// ub names `outer<i32>`, whose body reaches `late<i32>` and `inner<i32, i32>`.
// The bound of the second brings in the extension of `i32`, which ub writes
// too, and the body of `my` in it names `late<i32>`: an instance first met
// inside a reach and then named has its line. `inner` is only reached
import ua
import ub
fn main() -> i32 {
    return ua::use_a() + ub::use_b()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -O0 --print-ir 2>&1 || true; } > %t.ir
// RUN: awk '/CODEGEN C\+\+: .*mono_named\/named_late\/ub\.k/{p=1;next} /CODEGEN C\+\+:/{p=0} p' %t.ir | grep -E '^(extern )?template[ (s].*gen::' | grep -v '^template <' | %FileCheck %s --check-prefix=UB --implicit-check-not=template
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::late<signed int>)
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::outer<signed int>)

// REQUIRES: clang, llvm-nm
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 20
// RUN: %nm --defined-only -C %t.d/ua.o | %FileCheck %s --check-prefix=UAO
// UAO-DAG: gen::outer<int>(
// UAO-DAG: gen::inner<int, int>(
// RUN: %nm --defined-only -C %t.d/gen.o | %FileCheck %s --check-prefix=GENO
// GENO: gen::late<int>(
// RUN: %nm --defined-only -C %t.d/ub.o | %FileCheck %s --check-prefix=UBO --implicit-check-not=gen::outer --implicit-check-not=gen::late --implicit-check-not=gen::inner
// UBO: ub::use_b()
