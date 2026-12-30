// Scripts/sema_fuzz.py: which files of a test tree it takes as seeds, what a finding looks like on
// disk, and that its compiler flags are still the compiler's. A script that exits 7 stands in for a
// compiler that crashes and one that exits 0 for a compiler that accepts everything, so none of
// the layout and finding checks needs a real compile; the last two run the real compiler once.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t/c/sema/inputs %t/c/clang %t/c/bugs/triage
// RUN: printf '// RUN: x\nfn main() -> i32 { return 0 }\n' > %t/c/sema/ok.k
// RUN: printf 'fn dep() -> i32 { return 2 }\n' > %t/c/sema/norun.k
// RUN: cp %t/c/sema/norun.k %t/c/sema/inputs/dep.k && echo 'fn other() {}' >> %t/c/sema/inputs/dep.k
// RUN: printf '// RUN: x\nfn x() {}\n' > %t/c/clang/x.k && printf '// RUN: x\nfn t() {}\n' > %t/c/bugs/triage/t.k
// RUN: { echo '#!/bin/sh'; echo 'exit 7'; } > %t/crash.sh && { echo '#!/bin/sh'; echo 'exit 0'; } > %t/ok.sh && chmod +x %t/crash.sh %t/ok.sh
//
// Seeds: a file with a RUN line and a file under inputs/ are runnable; a file with neither, and
// the trees that are not suites (clang/, bugs/triage/), are skipped.
// RUN: %if !host-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/ok.sh --corpus %t/c --out %t/out-ok --seeds-only -j 2 2>&1 | %FileCheck %s --check-prefix=SEEDS %}
// SEEDS: seeds   2 runnable
// SEEDS: skipped: no RUN line and not a fixture: 1, not in a suite: 2
// SEEDS: hits per oracle: none
//
// A compiler that crashes: one finding, kept in a directory of its own with its inputs and a repro.
// RUN: %if !host-windows %{ { python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --corpus %t/c --out %t/out-crash --seeds-only -j 2 2>&1 || true; } | %FileCheck %s --check-prefix=CRASH %}
// CRASH: NEW [crash] crash/{{[0-9a-f]+}}: tc rc=7
// CRASH: 1 new signature(s)
// CRASH: hits per oracle: crash: 2
// RUN: %if !host-windows %{ ls %t/out-crash/crash/* | %FileCheck %s --check-prefix=FILES %}
// FILES-DAG: README
// FILES-DAG: min.k
// FILES-DAG: orig.k
// FILES-DAG: out.txt
// FILES-DAG: repro.sh
// FILES-DAG: signature.txt
// RUN: %if !host-windows %{ { python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --repro %t/c/sema/ok.k 2>&1 || true; } | %FileCheck %s --check-prefix=REPRO %}
// REPRO: [crash] tc: exit 7
// REPRO: 1 finding(s)
// RUN: %if !host-windows %{ { python3 %S/../../Scripts/parser_fuzz.py --kairo %t/crash.sh --repro %t/c/sema/ok.k 2>&1 || true; } | %FileCheck %s --check-prefix=PREPRO %}
// PREPRO: [crash] exit 7
// PREPRO: 1 finding(s)
//
// The real compiler accepts the flags the script passes and finds nothing in a clean file.
// RUN: python3 %S/../../Scripts/sema_fuzz.py --kairo %kairo_bin --repro %t/c/sema/ok.k 2>&1 | %FileCheck %s --check-prefix=REAL
// REAL: 0 finding(s)
// RUN: python3 %S/../../Scripts/parser_fuzz.py --kairo %kairo_bin --repro %t/c/sema/ok.k 2>&1 | %FileCheck %s --check-prefix=PREAL
// PREAL: 0 finding(s)
