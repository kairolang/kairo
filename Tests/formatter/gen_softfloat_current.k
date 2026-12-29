// The soft-float and float-method generators output what Lib/builtin/num
// holds, and an unknown argument writes nothing. --check writes nothing either.
// A formatter that fails stops the generator before it writes.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 -B %S/../../Scripts/gen.py softfloat --check --kfmt %kfmt
// RUN: { python3 -B %S/../../Scripts/gen.py softfloat --bogus 2>&1 || true; } | %FileCheck %s
// CHECK: usage:
// CHECK: unrecognized arguments: --bogus
// RUN: python3 -B %S/../../Scripts/gen.py float-ext --check --kfmt %kfmt
// RUN: { python3 -B %S/../../Scripts/gen.py softfloat --check --kfmt false 2>&1 || true; } | %FileCheck --check-prefix=FAILS %s
// FAILS-NOT: stale
// FAILS: false failed on f256_t.k
