// Scripts/destroy_fuzz.py: the programs it writes are the same every time, a release the program
// reports becomes a failure with its command, its control shapes pass on the real compiler, and
// the counting type itself sees a view read after its owner's release and a value never released.
// A script that writes an executable reporting a double release stands in for a faulty compiler.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/destroy_fuzz.py --emit %t/a | %FileCheck %s --check-prefix=EMIT
// RUN: python3 %S/../../Scripts/destroy_fuzz.py --emit %t/b > /dev/null
// RUN: diff -r %t/a %t/b
// EMIT: {{[0-9]+}} programs in
//
// RUN: { echo '#!/bin/sh'; echo 'printf "#!/bin/sh\necho FAIL double-release 0\necho STAT moves=0 copies=0 empties=0\n" > p'; echo 'chmod +x p'; } > %t/faulty.sh && chmod +x %t/faulty.sh
// RUN: %if !host-windows %{ { python3 %S/../../Scripts/destroy_fuzz.py --kairo %t/faulty.sh --out %t/faulty --filter 'arg_then_call.view' 2>&1 || true; } | %FileCheck %s --check-prefix=FOUND %}
// FOUND: arg_then_call.view: double-release
// FOUND: === arg_then_call: double-release  [view]
// FOUND: 1 shapes: 2 failure(s)
//
// RUN: python3 %S/../../Scripts/destroy_fuzz.py --kairo %kairo_bin --out %t/real --filter 'arg_then_literal.[vr]*' 2>&1 | %FileCheck %s --check-prefix=REAL
// REAL: 2 shapes: 0 failure(s), 0 with extra moves or copies, 0 rejected
//
// Faults planted in a control program, so the oracle does not depend on a compiler bug.
// RUN: sed 's/^var x = read2(mk().view(), 1)$/var r = mk()\nvar v = r.view()\nr.finally()\nv.read()\nvar p = @create Res()/' %t/a/arg_then_literal.view.k > %t/planted.k
// RUN: rm -f %t/planted.exe && %kairo %t/planted.k -o %t/planted.exe && %t/planted.exe | %FileCheck %s --check-prefix=PLANTED
// PLANTED: FAIL use-after-release 0
// PLANTED: FAIL never-released 1
