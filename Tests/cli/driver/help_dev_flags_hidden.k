// The compiler-development dumps and the test-only switches are
// kept out of --help and listed in --help-hidden, tagged [internal]. They
// still parse, so the harnesses that pass them keep working.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --help | %FileCheck %s --check-prefix=PLAIN
// PLAIN-NOT: --test-panic-type
// PLAIN-NOT: --test-panic-id-bits
// PLAIN-NOT: --test-fold-lie
// PLAIN-NOT: --print-cg
// PLAIN-NOT: --print-sema
// PLAIN-NOT: --print-lowered
// PLAIN-NOT: --print-emit-plan
// PLAIN-NOT: --print-symbols
// PLAIN-NOT: --incr-replay
// RUN: %kairo --help-hidden | %FileCheck %s --check-prefix=HIDDEN
// HIDDEN-DAG: --test-panic-type{{.*}}[internal]
// HIDDEN-DAG: --test-panic-id-bits{{.*}}[internal]
// HIDDEN-DAG: --test-fold-lie{{.*}}[internal]
// HIDDEN-DAG: --print-cg{{.*}}[internal]
// HIDDEN-DAG: --print-sema{{.*}}[internal]
// HIDDEN-DAG: --print-lowered{{.*}}[internal]
// HIDDEN-DAG: --print-emit-plan{{.*}}[internal]
// HIDDEN-DAG: --print-symbols{{.*}}[internal]
// HIDDEN-DAG: --incr-replay <value>{{.*}}[internal]
// HIDDEN-DAG: --incr-replay-in-place{{.*}}[internal]
// HIDDEN-DAG: --incr-replay-strict-cxx{{.*}}[internal]
// HIDDEN-DAG: --incr-replay-overlay{{.*}}[internal]
// HIDDEN-DAG: --incr-replay-observe{{.*}}[internal]
// HIDDEN-DAG: --incr-replay-two-tier{{.*}}[internal]
// HIDDEN-DAG: --incr-replay-dump <value>{{.*}}[internal]
// RUN: { %kairo --print-targets --test-panic-type --test-panic-id-bits 8 --test-fold-lie --print-cg --print-sema --print-lowered --print-emit-plan --print-symbols --incr-replay x --incr-replay-in-place --incr-replay-strict-cxx --incr-replay-overlay --incr-replay-observe --incr-replay-two-tier --incr-replay-dump d 2>&1 || true; } | %FileCheck %s --check-prefix=ACCEPTED
// ACCEPTED-NOT: U002E
// ACCEPTED: Registered targets:
