// A unit's key is a hash of its own stream, whatever the store holds when it
// is made: the build that fills an empty store makes the keys the next build
// looks up, so the second compiles nothing, and --force-recompile, which
// compiles every unit against a full store, writes the entries already there
// and no others. With -g the key also holds each token's file, line and
// column, so both are checked again under it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store/Hello.k -o %t.d/a --cache-dir %t.d/c --print-stats 2>&1 | %FileCheck %s --check-prefix=COLD
// COLD: [stats] incremental: 0 reused, [[N:[1-9][0-9]*]] compiled, [[N]] stored
// RUN: python3 %S/inputs/object_store/store.py tally "%t.d/c/kairo-cache-v*/*/objects/**/*.o" %t.d/n
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store/Hello.k -o %t.d/b --cache-dir %t.d/c --print-stats 2>&1 | %FileCheck %s --check-prefix=WARM
// WARM: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: cmp %t.d/a %t.d/b
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store/Hello.k -o %t.d/f --cache-dir %t.d/c --force-recompile --print-stats 2>&1 | %FileCheck %s --check-prefix=FORCE
// FORCE: [stats] incremental: 0 reused, {{[1-9][0-9]*}} compiled
// RUN: python3 %S/inputs/object_store/store.py tally "%t.d/c/kairo-cache-v*/*/objects/**/*.o" %t.d/n
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store/Hello.k -g -o %t.d/ga --cache-dir %t.d/g --print-stats 2>&1 | %FileCheck %s --check-prefix=COLD
// RUN: python3 %S/inputs/object_store/store.py tally "%t.d/g/kairo-cache-v*/*/objects/**/*.o" %t.d/gn
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store/Hello.k -g -o %t.d/gb --cache-dir %t.d/g --print-stats 2>&1 | %FileCheck %s --check-prefix=WARM
// RUN: cmp %t.d/ga %t.d/gb
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store/Hello.k -g -o %t.d/gf --cache-dir %t.d/g --force-recompile --print-stats 2>&1 | %FileCheck %s --check-prefix=FORCE
// RUN: python3 %S/inputs/object_store/store.py tally "%t.d/g/kairo-cache-v*/*/objects/**/*.o" %t.d/gn
// RUN: rm -rf %t.d
