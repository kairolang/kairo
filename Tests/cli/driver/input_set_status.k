// Incremental Sema asks whether a run would read what the recorded one read, and
// names the first input that differs. A file is compared by its stat where that
// can be trusted and by its bytes otherwise; a directory by the modules in it.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/../../sema/incremental/inputs/records %t.d/s
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=MISS
// MISS: incremental: miss: no record
//
// An edit in the clock tick of the record, of the same size: the stat is the
// recorded one and the bytes are not.
// RUN: cp -p %t.d/s/util.k %t.d/keep
// RUN: sed -e 's/\* 3/* 4/' %t.d/keep > %t.d/s/util.k && touch -r %t.d/keep %t.d/s/util.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=UTIL
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// UTIL: incremental: miss: changed: {{.*}}s/util.k
// HIT: incremental: hit, {{[1-9][0-9]*}} modules
//
// A touch: the bytes are read once, and the old stat it leaves is trusted from
// then on, unless every file is hashed.
// RUN: touch -t 202001010000 %t.d/s/util.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// RUN: cat %t.d/c/*/mod/run-*.txt | %FileCheck %s --check-prefix=STAMP
// STAMP: file {{1[0-9]+}} {{[0-9]+}} {{[0-9a-f]+}} {{.*}}s/util.k
// RUN: cp -p %t.d/s/util.k %t.d/keep
// RUN: sed -e 's/\* 4/* 5/' %t.d/keep > %t.d/s/util.k && touch -r %t.d/keep %t.d/s/util.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status --incr-paranoid | %FileCheck %s --check-prefix=UTIL
//
// A module or a directory added beside the graph's files, then taken away.
// Any other file there is no input.
// RUN: echo 'pub fn a() -> i32 = 1' > %t.d/s/extra.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=LIST
// RUN: rm %t.d/s/extra.k && mkdir %t.d/s/extra
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=LIST
// RUN: rmdir %t.d/s/extra
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=LIST
// RUN: echo hello > %t.d/s/notes.txt
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// LIST: incremental: miss: graph changed: {{.*}}/s{{$}}
//
// A file removed, and put back as it was.
// RUN: mv %t.d/s/shapes.k %t.d/away
// RUN: { cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status || true; } | %FileCheck %s --check-prefix=GONE
// RUN: mv %t.d/away %t.d/s/shapes.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=ANY
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// GONE: incremental: miss: removed: {{.*}}s/shapes.k
// ANY: incremental:
//
// A source and a header changed: the header, first by path, is named, and it
// leaves no part of the graph to keep.
// RUN: sed -e 's/return 2;/return 3;/' %t.d/s/hdr.h > %t.d/u && mv %t.d/u %t.d/s/hdr.h
// RUN: sed -e 's/\* 5/* 6/' %t.d/s/util.k > %t.d/u && mv %t.d/u %t.d/s/util.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I s s/main.k --type-check-only --cache-dir c --incremental-sema --print-incr-status --print-incr-plan | %FileCheck %s --check-prefix=BOTH
// BOTH: incremental: miss: changed: {{.*}}s/hdr.h
// BOTH: incremental: plan: re-check all {{[0-9]+}} modules (changed: {{.*}}s/hdr.h)
