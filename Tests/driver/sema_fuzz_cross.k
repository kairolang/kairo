// Scripts/sema_fuzz.py --cross: the programs it writes are the same for a seed, each comes in an
// inferred and a written form, a finding is kept in a directory of its own, and the compiler
// builds and runs the programs with the exit code the generator computed. A script that exits 7
// stands in for a compiler that crashes.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t
// RUN: { echo '#!/bin/sh'; echo 'exit 7'; } > %t/crash.sh && chmod +x %t/crash.sh
//
// The same seed writes the same programs; the two forms of a program differ.
// RUN: python3 %S/../../Scripts/sema_fuzz.py --cross-emit %t/a --seed 3 --iterations 6 | %FileCheck %s --check-prefix=EMIT
// RUN: python3 %S/../../Scripts/sema_fuzz.py --cross-emit %t/b --seed 3 --iterations 6 > /dev/null
// RUN: diff -r %t/a %t/b
// RUN: cmp -s %t/a/p0_inferred.k %t/a/p0_written.k; test $? -eq 1
// EMIT: p0: exit {{[0-9]+}}  {{[a-z+]+}}
// EMIT: p5: exit
//
// A compiler that crashes: one bucket, with both forms of the program kept.
// RUN: %if !host-windows %{ { python3 %S/../../Scripts/sema_fuzz.py --kairo %t/crash.sh --out %t/out --cross --seed 3 --iterations 4 -j 2 2>&1 || true; } | %FileCheck %s --check-prefix=CRASH %}
// CRASH: NEW [crash] tc rc=7
// CRASH: 4 programs
// CRASH: hits per oracle: crash: 8
// CRASH: 1 bucket(s)
// RUN: %if !host-windows %{ ls %t/out/cross/crash/* | %FileCheck %s --check-prefix=FILES %}
// FILES-DAG: README
// FILES-DAG: inferred.k
// FILES-DAG: signature.txt
// FILES-DAG: written.k
//
// The real compiler type-checks, builds and runs them, to the generator's exit code.
// RUN: python3 %S/../../Scripts/sema_fuzz.py --kairo %kairo_bin --out %t/real --cross --seed 3 --iterations 3 -j 2 --features bound,nullable,gclass,array,vec,tuple 2>&1 | %FileCheck %s --check-prefix=REAL
// REAL: 3 programs in {{[0-9]+}}s: 3 type-check clean in both forms, 3 built, 3 ran
// REAL: hits per oracle: none
