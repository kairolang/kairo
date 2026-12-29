// The interface PCH is built beside the objects' keys, and both write each
// file's stream from the file's one plan. A key does not say which was first:
// with one thread the PCH writes every stream before a key is made, and a run
// that builds no PCH then finds every object by its key. With eight threads
// the two overlap, and the program has the same bytes

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental %t.d/s
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/one/prog --cache-dir %t.d/c --interface-pch=on --threads=1 --print-stats 2>&1 | %FileCheck %s --check-prefix=COLD
// COLD: [stats] incremental: 0 reused, [[N:[0-9]+]] compiled, [[N]] stored
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/two/prog --cache-dir %t.d/c --interface-pch=on --print-stats 2>&1 | %FileCheck %s --check-prefix=SAME
// SAME: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/eight/prog --cache-dir %t.d/c8 --interface-pch=on --threads=8
// RUN: cmp %t.d/one/prog %t.d/eight/prog
// RUN: %t.d/eight/prog; test $? -eq 8
