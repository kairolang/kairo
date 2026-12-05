// A C macro that is no integer constant is reported where it is used, once
// per written use, with the reason and a note at its #define; nothing else
// is reported for the same mistake (no second error from the typer). A name
// no header defines is an unknown macro, as in a file with no ffi import.
// errors_eval_if.k and errors_array_len.k have the uses an earlier stage
// reads.

ffi "c" import "errors.h"

fn uses() -> i32 {
    var a = FN!
    var b = USES_FN!
    var c = FLT!
    var d = STR!
    var e = OVER!
    var f = DIVZ!
    var g = SHIFTY!
    var h = BOOLV!
    var i = EMPTY!
    var j = CYC_A!
    var k = UNKNOWN_ID!
    var l = PTR!
    var m = TOO_BIG!
    var n = SIZEOF!
    var o = NOPE!
    return GOOD! + GOOD!
}

fn main() -> i32 { return uses() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: errors.k:11:13: error [R001E]: 'FN' is a C macro that cannot be used as an integer constant: it is a function-like macro
// CHECK-NEXT: errors.h:2:9: note [R001N]: 'FN' is defined here
// CHECK-NEXT: errors.k:12:13: error [R001E]: 'USES_FN' is a C macro that cannot be used as an integer constant: it expands 'FN', a function-like macro
// CHECK-NEXT: errors.h:3:9: note [R001N]: 'USES_FN' is defined here
// CHECK-NEXT: errors.h:2:9: note [R001N]: 'FN' is defined here
// CHECK-NEXT: errors.k:13:13: error [R001E]: 'FLT' is a C macro that cannot be used as an integer constant: '1.5' is a floating constant
// CHECK-NEXT: errors.h:4:9: note [R001N]: 'FLT' is defined here
// CHECK-NEXT: errors.k:14:13: error [R001E]: 'STR' is a C macro that cannot be used as an integer constant: a string literal is not an integer
// CHECK-NEXT: errors.h:5:9: note [R001N]: 'STR' is defined here
// CHECK-NEXT: errors.k:15:13: error [R001E]: 'OVER' is a C macro that cannot be used as an integer constant: a '+' overflows 'int'
// CHECK-NEXT: errors.h:6:9: note [R001N]: 'OVER' is defined here
// CHECK-NEXT: errors.k:16:13: error [R001E]: 'DIVZ' is a C macro that cannot be used as an integer constant: division by zero
// CHECK-NEXT: errors.h:7:9: note [R001N]: 'DIVZ' is defined here
// CHECK-NEXT: errors.k:17:13: error [R001E]: 'SHIFTY' is a C macro that cannot be used as an integer constant: the shift '<< 40' is not within the width of 'int' (32 bits)
// CHECK-NEXT: errors.h:8:9: note [R001N]: 'SHIFTY' is defined here
// CHECK-NEXT: errors.k:18:13: error [R001E]: 'BOOLV' is a C macro that cannot be used as an integer constant: its value is a boolean, not an integer
// CHECK-NEXT: errors.h:9:9: note [R001N]: 'BOOLV' is defined here
// CHECK-NEXT: errors.k:19:13: error [R001E]: 'EMPTY' is a C macro that cannot be used as an integer constant: its body is empty
// CHECK-NEXT: errors.h:10:9: note [R001N]: 'EMPTY' is defined here
// CHECK-NEXT: errors.k:20:13: error [R001E]: 'CYC_A' is a C macro that cannot be used as an integer constant: it expands to itself through 'CYC_A'
// CHECK-NEXT: errors.h:11:9: note [R001N]: 'CYC_A' is defined here
// CHECK-NEXT: errors.k:21:13: error [R001E]: 'UNKNOWN_ID' is a C macro that cannot be used as an integer constant: 'no_such_name' is neither a macro nor an enumerator
// CHECK-NEXT: errors.h:13:9: note [R001N]: 'UNKNOWN_ID' is defined here
// CHECK-NEXT: errors.k:22:13: error [R001E]: 'PTR' is a C macro that cannot be used as an integer constant: it casts to 'void *', which is not an integer type
// CHECK-NEXT: errors.h:14:9: note [R001N]: 'PTR' is defined here
// CHECK-NEXT: errors.k:23:13: error [R001E]: 'TOO_BIG' is a C macro that cannot be used as an integer constant: '99999999999999999999' fits no C integer type
// CHECK-NEXT: errors.h:15:9: note [R001N]: 'TOO_BIG' is defined here
// CHECK-NEXT: errors.k:24:13: error [R001E]: 'SIZEOF' is a C macro that cannot be used as an integer constant: 'sizeof' cannot appear in a constant
// CHECK-NEXT: errors.h:16:9: note [R001N]: 'SIZEOF' is defined here
// CHECK-NEXT: errors.k:25:13: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
