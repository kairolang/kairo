// Two headers defining one entity identically, each imported by a different
// Kairo file of one program. Every header a program imports is compiled into
// one C++ translation unit, so each of these defined in both is a
// redefinition, reported at type check (R001E) instead of by the backend once
// per object: a struct, an inline function, a class template, a plain enum
// and an enum class, the internal-linkage ones (a `static inline` function, a
// namespace-scope `const`, a struct in an anonymous namespace), and a C
// header's `int counter;`. A function only declared in both is not. One
// header reached from both files (its `static inline` and `const` included),
// a struct declared in one file's header and defined in the other's, and a
// `static` function the same way, are one definition each: that program
// type-checks, in both header-set modes, builds and runs.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.e
// RUN: { %kairo -I %S/inputs/redefined_identical_two_files %S/inputs/redefined_identical_two_files/main.k --type-check-only --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: {{i[12]}}.h:1:8: error [R001E]: 'Base' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:2:12: error [R001E]: 'twice' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:3:27: error [R001E]: 'Box' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:5:6: error [R001E]: 'Color' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:6:12: error [R001E]: 'Mode' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:7:19: error [R001E]: 'helper' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:8:11: error [R001E]: 'K' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:9:20: error [R001E]: '{{.*}}A' is defined by two imported headers
// CHECK-DAG: {{c[12]}}.h:1:5: error [R001E]: 'counter' is defined by two imported headers
// CHECK-DAG: {{i[12]}}.h:1:8: note [{{[A-Z0-9]+}}]: the other definition of 'Base'
// CHECK-DAG: note [{{[A-Z0-9]+}}]: '{{i[12]}}.h' and '{{i[12]}}.h' both define 'Base': every C++ header a Kairo file imports is parsed into one translation unit, and one program sees one definition of each C/C++ entity, so two headers cannot both define the same name, whichever Kairo files import them; import only one of them, put one of the definitions in a namespace, or give it a different name
// CHECK-NOT: 'declared_only' is defined
// RUN: { %kairo -I %S/inputs/redefined_identical_two_files %S/inputs/redefined_identical_two_files/main.k --type-check-only --cache-dir %t.e -fno-shared-header-set 2>&1 || true; } | grep -c 'error \[R001E\]' | %FileCheck %s --check-prefix=COUNT
// COUNT: 9
// RUN: rm -rf %t.f %t.g %t.exe
// RUN: %kairo -I %S/inputs/redefined_identical_two_files %S/inputs/redefined_identical_two_files/ok_main.k --type-check-only --cache-dir %t.f 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo -I %S/inputs/redefined_identical_two_files %S/inputs/redefined_identical_two_files/ok_main.k --type-check-only --cache-dir %t.g -fno-shared-header-set 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
// RUN: %kairo -I %S/inputs/redefined_identical_two_files %S/inputs/redefined_identical_two_files/ok_main.k -o %t.exe --cache-dir %t.f
// RUN: %t.exe
