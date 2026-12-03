// A C++ file that includes a Kairo file (inputs/host_include/main.cpp
// includes shapes.k): the unit stays a C++ unit and its own declarations
// keep their C++ names, while what shapes.k declares is named as in a
// Kairo unit.

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: dwarfdump, clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/host_include && %kairo -g -O0 main.cpp -o %t.d/app --cache-dir %t.d/c
// RUN: %t.d/app
//
// The host's unit is a C++ one. Its `c` is typed with the Kairo record
// under its Kairo name, which is the name the unit of shapes.k defines it
// under; its own `Tally` stays in its namespace.
// RUN: %dwarfdump --debug-info %t.d/app | grep -E 'DW_TAG_compile_unit|DW_AT_language|DW_TAG_namespace|DW_AT_name' | %FileCheck %s --check-prefix=HOST
// HOST:      DW_AT_language{{.*}}(DW_LANG_C_plus_plus
// HOST-NEXT: DW_AT_name{{.*}}main.cpp")
// HOST:      DW_TAG_namespace
// HOST-NEXT: DW_AT_name{{.*}}("host")
// HOST-NEXT: DW_AT_name{{.*}}("Tally")
// HOST:      DW_AT_name{{.*}}("twice")
// HOST-NOT:  DW_TAG_compile_unit
// HOST:      DW_AT_name{{.*}}("shapes::Circle")
//
// What shapes.k declares, in its own unit.
// RUN: %dwarfdump --regex --name='^(c|none|empty|fallback|xs)$' %t.d/app | grep -E 'DW_AT_(name|type|decl_file)' | grep -B2 'shapes.k' | grep -E 'DW_AT_(name|type)' | sort -u | %FileCheck %s --check-prefix=KAIRO
// KAIRO:      DW_AT_name{{.*}}("c")
// KAIRO-NEXT: DW_AT_name{{.*}}("empty")
// KAIRO-NEXT: DW_AT_name{{.*}}("fallback")
// KAIRO-NEXT: DW_AT_name{{.*}}("none")
// KAIRO-NEXT: DW_AT_name{{.*}}("xs")
// KAIRO-DAG:  DW_AT_type{{.*}} "[i32]")
// KAIRO-DAG:  DW_AT_type{{.*}} "i32?")
// KAIRO-DAG:  DW_AT_type{{.*}} "shapes::Circle")
//
// RUN: %dwarfdump --name='shapes::total_area' --name='shapes::first_or' --name='Circle::area' %t.d/app | grep -E 'DW_AT_(name|linkage_name)' | sort -u | %FileCheck %s --check-prefix=FN --implicit-check-not=DW_AT_linkage_name
// FN:      DW_AT_name{{.*}}("Circle::area")
// FN-NEXT: DW_AT_name{{.*}}("shapes::first_or")
// FN-NEXT: DW_AT_name{{.*}}("shapes::total_area")
