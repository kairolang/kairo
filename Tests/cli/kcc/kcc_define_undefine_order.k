// kcc applies -D and -U in command-line order, as clang does: the last word
// for a name wins, and a second -D of a defined name replaces its value with
// clang's redefinition warning. Each case runs through kcc and the bundled
// clang against the same checks.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, clang
// RUN: %kcc -E -P -UKAIRO_ORDER_X -DKAIRO_ORDER_X %S/inputs/macro_order.c | %FileCheck %s --check-prefix=DEF
// RUN: %bundled_clang -E -P -UKAIRO_ORDER_X -DKAIRO_ORDER_X %S/inputs/macro_order.c | %FileCheck %s --check-prefix=DEF
// DEF: order_defined 1
// RUN: %kcc -E -P -DKAIRO_ORDER_X -UKAIRO_ORDER_X %S/inputs/macro_order.c | %FileCheck %s --check-prefix=UNDEF
// RUN: %bundled_clang -E -P -DKAIRO_ORDER_X -UKAIRO_ORDER_X %S/inputs/macro_order.c | %FileCheck %s --check-prefix=UNDEF
// UNDEF: order_undefined
// RUN: %kcc -E -P -DKAIRO_ORDER_X=1 -DKAIRO_ORDER_X=2 %S/inputs/macro_order.c 2>&1 | %FileCheck %s --check-prefixes=VAL,KCC-WARN
// RUN: %bundled_clang -E -P -DKAIRO_ORDER_X=1 -DKAIRO_ORDER_X=2 %S/inputs/macro_order.c 2>&1 | %FileCheck %s --check-prefixes=VAL,CLANG-WARN
// KCC-WARN: warning [C562W]: <command line>:2:9: 'KAIRO_ORDER_X' macro redefined
// CLANG-WARN: <command line>:2:9: warning: 'KAIRO_ORDER_X' macro redefined [-Wmacro-redefined]
// VAL: order_defined 2
