// A file reads only macros its own C headers define. Defined only by a
// header another file imports: an error, with a note at that definition. A
// predefined macro: an error naming it as one. Undefined by the file's own
// header: an error at the #undef. A body that reads a name only another
// header declares or defines: an error, with a note at that declaration.
// Per list, the other file's header is not in this file's set at all.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/vis && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SHARED --implicit-check-not="error ["
// RUN: cd %S/inputs/vis && { %kairo main.k --type-check-only -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --check-prefix=LIST --implicit-check-not="error ["
// SHARED: user.k:4:13: error [R001E]: 'ONLY_B' is not defined by a header this file imports
// SHARED-NEXT: b.h:2:9: note [R001N]: 'ONLY_B' is defined in 'b.h', which this file does not import
// SHARED-NEXT: user.k:5:13: error [R001E]: '__INT_MAX__' is not defined by a header this file imports
// SHARED-NEXT: note [R001N]: '__INT_MAX__' is a predefined or command-line macro; '__INT_MAX__!' reads only macros the headers this file imports define
// SHARED-NEXT: user.k:6:13: error [R001E]: 'GONE' is not a C macro of the headers this file imports: the last of them to mention it undefines it
// SHARED-NEXT: a.h:3:8: note [R001N]: 'GONE' is undefined here
// SHARED-NEXT: user.k:7:13: error [R001E]: 'USE_OUT' is a C macro that cannot be used as an integer constant: 'E_OUT' is neither a macro nor an enumerator
// SHARED-NEXT: a.h:5:9: note [R001N]: 'USE_OUT' is defined here
// SHARED-NEXT: b.h:3:8: note [R001N]: 'E_OUT' is declared in 'b.h', which this file does not import
// SHARED-NEXT: user.k:8:13: error [R001E]: 'USE_B' is a C macro that cannot be used as an integer constant: 'ONLY_B' is neither a macro nor an enumerator
// SHARED-NEXT: a.h:6:9: note [R001N]: 'USE_B' is defined here
// SHARED-NEXT: b.h:2:9: note [R001N]: 'ONLY_B' is defined in 'b.h', which this file does not import
// LIST: user.k:4:13: error [R013E]: unknown macro 'ONLY_B!' (macros must be defined or imported before use)
// LIST: user.k:5:13: error [R001E]: '__INT_MAX__' is not defined by a header this file imports
// LIST: user.k:6:13: error [R001E]: 'GONE' is not a C macro of the headers this file imports
// LIST: user.k:7:13: error [R001E]: 'USE_OUT' is a C macro that cannot be used as an integer constant: 'E_OUT' is neither a macro nor an enumerator
// LIST-NEXT: a.h:5:9: note [R001N]: 'USE_OUT' is defined here
// LIST-NEXT: user.k:8:13: error [R001E]: 'USE_B' is a C macro that cannot be used as an integer constant: 'ONLY_B' is neither a macro nor an enumerator
// LIST-NEXT: a.h:6:9: note [R001N]: 'USE_B' is defined here
