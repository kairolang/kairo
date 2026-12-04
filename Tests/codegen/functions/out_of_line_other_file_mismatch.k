// A definition in another file than its class that matches no member is a
// Kairo error at the definition, as in the class's own file.

// RUN: cd %S/inputs/out_of_line_other_file_bad && { %kairo app.k --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: cd %S/inputs/out_of_line_other_file_bad && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD

// CHECK: app.k:3:1: error [R031E]: out-of-line definition of 'area' does not match any declaration in 'Shape'
// CHECK: app.k:7:1: error [R031E]: out-of-line definition of 'perimeter' does not match any declaration in its scope

// BUILD-NOT: CL001E
// BUILD: error [R031E]
