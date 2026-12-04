// An eval member and a member template declared in one file
// (inputs/undefined_function_use_files/gauge.k) and used in others. Defined
// out of line in gauge_impl.k, they are fine wherever they are used, the
// class's own file included, whose Sema runs before gauge_impl.k's. Defined
// nowhere, each use is an error in the file of the use, with a note at the
// declaration in gauge.k. A program without gauge_impl.k defines neither.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/undefined_function_use_files && %kairo app_defined.k --type-check-only
// RUN: cd %S/inputs/undefined_function_use_files && %kairo app_defined.k -o %t.exe
// RUN: %t.exe; test $? -eq 23
// RUN: cd %S/inputs/undefined_function_use_files && { %kairo app_undefined.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=UNDEF --implicit-check-not="error ["
// RUN: cd %S/inputs/undefined_function_use_files && { %kairo app_alone.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ALONE --implicit-check-not="error ["

// UNDEF: app_undefined.k:4:22: error [SC001E]: 'missing' is used but no file defines it; an eval function is evaluated from its body
// UNDEF: gauge.k:10:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'missing' is forward-declared here and never defined
// UNDEF: app_undefined.k:8:18: error [SC001E]: 'lost' is used but no file defines it; each instance of a member template is made from its body
// UNDEF: gauge.k:11:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'lost' is forward-declared here and never defined

// ALONE: gauge.k:15:19: error [SC001E]: 'sq' is used but no file defines it; an eval function is evaluated from its body
// ALONE: gauge.k:8:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'sq' is forward-declared here and never defined
// ALONE: gauge.k:15:29: error [SC001E]: 'conv' is used but no file defines it; each instance of a member template is made from its body
// ALONE: gauge.k:9:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'conv' is forward-declared here and never defined
