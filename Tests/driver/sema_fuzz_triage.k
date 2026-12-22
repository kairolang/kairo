// Scripts/sema_fuzz.py --cross: a crash bucket is reduced to min.k with a repro.sh, every run writes
// SUMMARY.md, a bucket named in --known is not new (the exit status stays 0), and --no-build stops
// after the type-check. A script that exits 7 on a program with `fn t0` stands in for a compiler that crashes.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t
// A Windows python cannot start the stub, a shell script.
//
// RUN: %if !system-windows %{ { echo '#!/bin/sh'; echo 'for f; do :; done'; echo 'grep -q "fn t0" "$f" && exit 7'; echo 'exit 0'; } > %t/stub.sh && chmod +x %t/stub.sh %}
//
// RUN: %if !system-windows %{ { python3 %S/../../Scripts/sema_fuzz.py --kairo %t/stub.sh --out %t/out --cross --seed 3 --iterations 3 -j 2 2>&1 || true; } | %FileCheck %s --check-prefix=MIN %}
// MIN: NEW [crash] tc rc=7
// MIN: minimized [crash] tc rc=7: min.k from the inferred form
// RUN: %if !system-windows %{ cat %t/out/cross/crash/*/min.k | %FileCheck %s --check-prefix=MINK %}
// MINK: fn t0
// MINK-NOT: fn t1
// RUN: %if !system-windows %{ { %t/out/cross/crash/*/repro.sh || true; } | %FileCheck %s --check-prefix=REPRO %}
// REPRO: REPRODUCED: exit 7
// RUN: %if !system-windows %{ cat %t/out/SUMMARY.md | %FileCheck %s --check-prefix=SUM %}
// SUM: 1 bucket(s), 1 not in the known list.
// SUM: | cross/crash/{{[0-9a-f]+}} | crash | tc rc=7 | 6 | yes | NEW |
//
// A known bucket is not new: same run, exit status 0.
// RUN: %if !system-windows %{ ls %t/out/cross/crash | sed 's|^|cross/crash/|; s|$|  # ticketed|' > %t/known.txt %}
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/stub.sh --out %t/out2 --cross --seed 3 --iterations 3 -j 2 --known %t/known.txt --min-budget 0 > /dev/null %}
// RUN: %if !system-windows %{ cat %t/out2/SUMMARY.md | %FileCheck %s --check-prefix=KNOWN %}
// KNOWN: 1 bucket(s), 0 not in the known list.
// KNOWN: | ticketed |
//
// --no-build against the real compiler: type-checked, nothing built or run, nothing found.
// RUN: python3 %S/../../Scripts/sema_fuzz.py --kairo %kairo_bin --out %t/real --cross --no-build --seed 3 --iterations 2 -j 2 --features bound,nullable,gclass 2>&1 | %FileCheck %s --check-prefix=REAL
// REAL: 2 programs in {{[0-9]+}}s: 2 type-check clean in both forms, 0 built, 0 ran
// REAL: 0 bucket(s)
// RUN: cat %t/real/SUMMARY.md | %FileCheck %s --check-prefix=RSUM
// RSUM: 0 bucket(s), 0 not in the known list.
