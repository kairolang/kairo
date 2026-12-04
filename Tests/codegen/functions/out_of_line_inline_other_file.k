// An `inline` member defined out of line in another file than its class
// (inputs/out_of_line_inline_other_file) is no definition of the in-class
// declaration: an inline body is part of the class's interface, so it is
// written in the class's file (language/functions-declarations.mdx).

// RUN: cd %S/inputs/out_of_line_inline_other_file && { %kairo app.k --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: cd %S/inputs/out_of_line_inline_other_file && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --implicit-check-not=CL001E

// CHECK: gauge.k:6:9: error [R062E]: 'twice' is declared inline but has no body; inline puts the body in the interface, so it must be defined in this file

// BUILD: error [R062E]
