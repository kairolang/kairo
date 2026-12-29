// mono_named/reach_ids/main.k -- exit 2
// Without optimization ub lists `top<i32>`, the one instance it names. The
// other three, which only that body reaches, have no line there: `mid<i32>`,
// `raise<i32>` and the panic result between them. clang instantiates their
// inline bodies in ub to check them, so the type id of `Bad` is there
import ua
import ub
fn main() -> i32 {
    return ua::use_a() + ub::use_b()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -O0 --print-ir 2>&1 || true; } > %t.ir
// RUN: awk '/CODEGEN C\+\+: .*mono_named\/reach_ids\/ub\.k/{p=1;next} /CODEGEN C\+\+:/{p=0} p' %t.ir > %t.ub
// RUN: grep -cE '^template ?<> struct __kairo_tid<.*gen::Bad>' %t.ub | %FileCheck %s --check-prefix=IDS
// IDS: {{^1$}}
// RUN: grep -E '^(extern )?template[ (s].*gen::' %t.ub | grep -v '^template <' | %FileCheck %s --check-prefix=UB --implicit-check-not=template
// UB: {{^}}extern template signed int({{ ?}}::{{([A-Za-z_]+::)*}}gen::top<signed int>)

// REQUIRES: clang, llvm-nm
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 2
// RUN: %nm --defined-only -C %t.d/ua.o | %FileCheck %s --check-prefix=UAO
// UAO-DAG: gen::top<int>(
// UAO-DAG: gen::mid<int>(
// UAO-DAG: gen::raise<int>(
// UAO-DAG: Panic<int, gen::Bad>::
// RUN: %nm --defined-only -C %t.d/ub.o | %FileCheck %s --check-prefix=UBO --implicit-check-not=gen::
// UBO: ub::use_b()
