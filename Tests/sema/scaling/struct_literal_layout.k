// Records with tens of thousands of fields: the stored order is picked, and
// each field placed, by work for the record as a whole, never once per field
// over all the fields.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/gen_scaling.py record_mixed 40000 > %t.d/mixed.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/mixed.k
// RUN: python3 %S/gen_scaling.py record_zst 12000 > %t.d/zst.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/zst.k
// RUN: python3 %S/gen_scaling.py record_generic 60000 > %t.d/generic.k
// RUN: ulimit -t 20; %kairo --type-check-only %t.d/generic.k
