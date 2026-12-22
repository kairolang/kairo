// Scripts/sema_fuzz.py as the weekly job runs it: a finding that Scripts/sema_fuzz_known.txt does not
// list makes the exit status 1, a listed one leaves it 0, in the mutation run and in --cross. --time
// without --iterations runs until the time is up. A compiler that cannot be started is a failure, not a
// clean run. A script that exits 7 stands in for a compiler that crashes.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t/corpus/inputs
// RUN: cp %s %t/corpus/inputs/seed.k
// A Windows python cannot start the stub, a shell script.
// RUN: %if !system-windows %{ { echo '#!/bin/sh'; echo 'exit 7'; } > %t/crash.sh && { echo '#!/bin/sh'; echo 'exit 0'; } > %t/ok.sh && chmod +x %t/crash.sh %t/ok.sh %}
//
// Mutants: not listed in the repository's file, then listed.
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --corpus %t/corpus --out %t/mut --seed 3 --iterations 4 -j 2 --min-budget 0 --known %S/../../Scripts/sema_fuzz_known.txt > /dev/null; test $? -eq 1 %}
// RUN: %if !system-windows %{ ls %t/mut/crash | sed 's|^|crash/|; s|$|  # on record|' > %t/mut.txt %}
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --corpus %t/corpus --out %t/mut2 --seed 3 --iterations 4 -j 2 --min-budget 0 --known %t/mut.txt > /dev/null %}
//
// --cross: the same, and the mutants' list does not cover it.
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --out %t/x --cross --seed 3 --iterations 3 -j 2 --min-budget 0 --known %t/mut.txt > /dev/null; test $? -eq 1 %}
// RUN: %if !system-windows %{ ls %t/x/cross/crash | sed 's|^|cross/crash/|; s|$|  # on record|' > %t/x.txt %}
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --out %t/x2 --cross --seed 3 --iterations 3 -j 2 --min-budget 0 --known %t/x.txt > /dev/null %}
//
// --time alone is the limit: more than the 100 programs of a run with neither.
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/ok.sh --out %t/long --cross --no-build --seed 3 --time 5 -j 4 | %FileCheck %s --check-prefix=LONG %}
// LONG: 200 programs,
//
// A diagnostic in a file under an -I directory of the compile is not a finding; without the -I it is.
// The stub sits two directories down: the tree above the compiler's bin is its library.
// RUN: %if !system-windows %{ mkdir -p %t/inc %t/tool/bin && echo 'fn f() {}' > %t/inc/lib.k && { echo '#!/bin/sh'; echo "echo '%t/inc/lib.k:1:1: warning [SC388W]: w'"; } > %t/tool/bin/warn.sh && chmod +x %t/tool/bin/warn.sh %}
// RUN: %if !system-windows %{ python3 %S/../../Scripts/sema_fuzz.py --kairo %t/tool/bin/warn.sh --out %t/inc-out --repro %t/corpus/inputs/seed.k -- -I %t/inc | %FileCheck %s --check-prefix=INC %}
// INC: 0 finding(s)
// RUN: %if !system-windows %{ { python3 %S/../../Scripts/sema_fuzz.py --kairo %t/tool/bin/warn.sh --out %t/inc-out --repro %t/corpus/inputs/seed.k || true; } | %FileCheck %s --check-prefix=FOREIGN %}
// FOREIGN: sig: 'tc foreign-file SC388W'
//
// The compiler is a file that cannot be executed.
// RUN: %if !system-windows %{ echo > %t/noexec; python3 %S/../../Scripts/sema_fuzz.py --kairo %t/noexec --corpus %t/corpus --out %t/broken --seed 3 --iterations 2 -j 2 > /dev/null 2>&1; test $? -eq 1 %}
