// mono_named/instantiated_here/main.k -- exit 28
// ub compiles three bodies for itself although ua compiles them too: an
// `@always_inline` one, one of a `<T: type>` class and one of an instance over
// a size, which the backend computes. `all<i32>` reaches each before ub names it.
// What the three reach has its line in ub, so ua alone defines it
import ua
import ub
fn main() -> i32 {
    return ua::use_a() + ub::use_b()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics -O0 --print-ir 2>&1 || true; } > %t.ir
// RUN: awk '/CODEGEN C\+\+: .*mono_named\/instantiated_here\/ub\.k/{p=1;next} /CODEGEN C\+\+:/{p=0} p' %t.ir | grep -E '^(extern )?template[ (s].*gen::' | grep -v '^template <' | %FileCheck %s --check-prefix=UB
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::all<signed int>)
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::hot<signed int>)
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::hot_leaf<
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::duck_leaf<
// UB-DAG: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::sized_leaf<

// REQUIRES: clang, llvm-nm
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -fduck-generics -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 28
// RUN: %nm --defined-only -C %t.d/ua.o | %FileCheck %s --check-prefix=UAO
// UAO-DAG: gen::hot_leaf<
// UAO-DAG: gen::duck_leaf<
// UAO-DAG: gen::sized_leaf<
// RUN: %nm --defined-only -C %t.d/ub.o | %FileCheck %s --check-prefix=UBO --implicit-check-not="_leaf<"
// UBO: ub::use_b()
