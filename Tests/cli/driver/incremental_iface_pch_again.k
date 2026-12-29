// A unit clang refuses under the interface PCH is compiled again without it,
// and when that compile is clean, the build is. mb.k's one call is such a
// unit: the PCH holds an instance that ma.k needs and mb.k may not see.
// Its object is not stored, since its key says it was made under the PCH

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %S/inputs/iface_pch_again %S/inputs/iface_pch_again/main.k -o %t.d/a1 --cache-dir %t.d/c --interface-pch=on --print-stats 2>&1 | %FileCheck %s --check-prefix=ONE
// ONE-NOT: error
// ONE: [stats] incremental: 0 reused, {{[0-9]+}} compiled, {{[0-9]+}} stored
// RUN: %t.d/a1; test $? -eq 12
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %S/inputs/iface_pch_again %S/inputs/iface_pch_again/main.k -o %t.d/a2 --cache-dir %t.d/c --interface-pch=on --print-stats 2>&1 | %FileCheck %s --check-prefix=TWO
// TWO-NOT: error
// TWO: [stats] incremental: {{[0-9]+}} reused, 1 compiled, 0 stored
// RUN: %t.d/a2; test $? -eq 12
