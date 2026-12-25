// Without -finfer-purity no function of a user file carries an attribute or a
// speculatable mark, written or inferred, whether or not inference runs. The
// check of a written promise does not change: inference still answers it, over
// any number of calls and modules, and with -fno-infer-purity the call of an
// unpromised function is an error.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/withheld_marks && { %kairo main.k --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=BARE --implicit-check-not="error [" --implicit-check-not="((const)) signed int {{((mid|helper)::)?}}{{sq|kept|through_kept|plain|wrapped|wrapped_twice}}(" --implicit-check-not="((pure)) signed int {{((mid|helper)::)?}}{{sq|kept|through_kept|plain|wrapped|wrapped_twice}}(" --implicit-check-not="((const)) bool {{((mid|helper)::)?}}{{kept_pred|positive|wrapped_pred}}(" --implicit-check-not="((pure)) bool {{((mid|helper)::)?}}{{kept_pred|positive|wrapped_pred}}(" --implicit-check-not="kept_pred, ::__kairo_spec" --implicit-check-not="positive, ::__kairo_spec"
// BARE: CODEGEN C++

// RUN: cd %S/inputs/withheld_marks && { %kairo main.k -finfer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=ON --implicit-check-not="error ["
// ON-DAG: ((const)) signed int {{(helper::)?}}plain(
// ON-DAG: ((const)) signed int {{(mid::)?}}wrapped(
// ON-DAG: ((const)) signed int wrapped_twice(
// ON-DAG: ((const)) bool wrapped_pred(
// ON-DAG: wrapped_pred, ::__kairo_spec
// ON-DAG: positive, ::__kairo_spec

// RUN: cd %S/inputs/withheld_marks && { %kairo main.k -fno-infer-purity --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE: error [SC200E]: 'wrapped' is const, so it cannot call 'plain'

// RUN: cd %S/inputs/withheld_marks && { %kairo spec.k --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=SPEC --implicit-check-not="error [" --implicit-check-not="((const)) signed int {{((mid|helper)::)?}}{{pick<bool>|pick|direct|via|through|via_nested|through_nested|via_over|through_over}}(" --implicit-check-not="((pure)) signed int {{((mid|helper)::)?}}{{pick<bool>|pick|direct|via|through|via_nested|through_nested|via_over|through_over}}("
// SPEC: CODEGEN C++: {{.*}}spec.k

// RUN: cd %S/inputs/withheld_marks && { %kairo spec.k -finfer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=SPECON --implicit-check-not="error ["
// SPECON: ((const)) signed int direct(

// RUN: cd %S/inputs/withheld_marks && { %kairo far_main.k --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=FAR --implicit-check-not="error [" --implicit-check-not="((const)) signed int {{((mid|helper)::)?}}{{far_size|far_twice|far_sides|far_pick}}(" --implicit-check-not="((pure)) signed int {{((mid|helper)::)?}}{{far_size|far_twice|far_sides|far_pick}}("
// FAR: CODEGEN C++: {{.*}}far_user.k

// RUN: cd %S/inputs/withheld_marks && { %kairo virt.k --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=VIRT --implicit-check-not="error [" --implicit-check-not="((const)) signed int {{((mid|helper)::)?}}{{through_virtual|through_cxx}}(" --implicit-check-not="((pure)) signed int {{((mid|helper)::)?}}{{through_virtual|through_cxx}}("
// VIRT: signed int through_cxx(
// RUN: cd %S/inputs/withheld_marks && { %kairo virt.k -fno-infer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=VIRT --implicit-check-not="error [" --implicit-check-not="((const)) signed int {{((mid|helper)::)?}}{{through_virtual|through_cxx}}(" --implicit-check-not="((pure)) signed int {{((mid|helper)::)?}}{{through_virtual|through_cxx}}("
