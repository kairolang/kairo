// Two headers that both define `struct Base`, imported by one file: the
// note under clang's redefinition names the ways out that work. Moving the
// imports into different Kairo files is not one of them: one program sees
// one definition of each C/C++ entity, so the split program (split_main.k
// imports h2.h, its import split_h1.k imports h1.h) is R073E instead. The
// note covers any redefined name, a function included (func_main.k).

ffi "c++" import "h1.h"
ffi "c++" import "h2.h"

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -I %S/inputs/redefined_struct_two_imports %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: h2.h:1:8: error [CL001E]: redefinition of 'Base'
// CHECK-NEXT: h1.h:1:8: note [I900N]: previous definition is here
// CHECK-NEXT: note [I900N]: 'h1.h' and 'h2.h' both define 'Base': every C++ header a Kairo file imports is parsed into one translation unit, and one program sees one definition of each C/C++ entity, so two headers cannot both define the same name, whichever Kairo files import them; import only one of them, put one of the definitions in a namespace, or give it a different name
// CHECK-NOT: different Kairo files
// RUN: rm -rf %t.d
// RUN: { %kairo -I %S/inputs/redefined_struct_two_imports %S/inputs/redefined_struct_note_remedy/split_main.k --type-check-only --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=SPLIT
// SPLIT: h1.h:1:15: error [R073E]: 'Base' is defined differently by two imported headers
// SPLIT-NEXT: h2.h:1:1: note [I900N]: the definition of 'Base' Kairo uses
// RUN: { %kairo -I %S/inputs/redefined_struct_note_remedy %S/inputs/redefined_struct_note_remedy/func_main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FUNC
// FUNC: f2.h:1:12: error [CL001E]: redefinition of 'g'
// FUNC-NEXT: f1.h:1:12: note [I900N]: previous definition is here
// FUNC-NEXT: note [I900N]: 'f1.h' and 'f2.h' both define 'g': every C++ header a Kairo file imports is parsed into one translation unit, and one program sees one definition of each C/C++ entity, so two headers cannot both define the same name, whichever Kairo files import them; import only one of them, put one of the definitions in a namespace, or give it a different name
// FUNC-NOT: a type of the same name
