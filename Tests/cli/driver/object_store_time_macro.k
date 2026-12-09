// An object that expands __DATE__, __TIME__ or __TIMESTAMP__ holds when it
// was built, so the store neither serves nor keeps it: the unit whose header
// expands one compiles again on every build and adds no entry, and the
// builtin units are still reused. --source-date-epoch fixes the three, is
// part of every key, and the second build with it reuses every unit.
//
// Whether a header expands one is what the parse did, not what the header
// says: n.h names all three in a comment, a string and an #ifdef and
// expands none, so its unit is reused.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %S/inputs/object_store_time/inc %S/inputs/object_store_time/main.k -o %t.d/a -v 2>&1 | %FileCheck %s --check-prefix=FIRST
// FIRST: incremental: not stored {{.*}}main{{.*}}: it expands __DATE__, __TIME__ or __TIMESTAMP__
// RUN: python3 %S/inputs/object_store/store.py tally '%t.d/store/kairo-cache-v*/*/objects/*' %t.d/n
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %S/inputs/object_store_time/inc %S/inputs/object_store_time/main.k -o %t.d/b -v 2>&1 | %FileCheck %s --check-prefix=AGAIN
// AGAIN-DAG: incremental: reused builtin::
// AGAIN-DAG: incremental: compiling {{.*}}main (a header it reaches expands __DATE__, __TIME__ or __TIMESTAMP__)
// AGAIN: linked {{.*}}b
// RUN: python3 %S/inputs/object_store/store.py tally '%t.d/store/kairo-cache-v*/*/objects/*' %t.d/n
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %S/inputs/object_store_time/inc %S/inputs/object_store_time/main.k --source-date-epoch=0 -o %t.d/c
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %S/inputs/object_store_time/inc %S/inputs/object_store_time/main.k --source-date-epoch=0 -o %t.d/d -v 2>&1 | %FileCheck %s --check-prefix=FIXED --implicit-check-not='incremental: compiling'
// FIXED: incremental: reused {{.*}}main
// FIXED: linked {{.*}}d
//
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %S/inputs/object_store_time/note %S/inputs/object_store_time/note.k -o %t.d/e
// RUN: rm -f %t.d/f
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %S/inputs/object_store_time/note %S/inputs/object_store_time/note.k -o %t.d/f -v 2>&1 | %FileCheck %s --check-prefix=NOTE --implicit-check-not='incremental: compiling'
// NOTE: incremental: reused {{.*}}note
// NOTE: linked {{.*}}f
// RUN: %t.d/f; test $? -eq 3
// RUN: rm -rf %t.d
