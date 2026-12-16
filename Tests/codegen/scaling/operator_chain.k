// One operator over more operands than clang allows open brackets (2048): the
// backend gets one flat expression, not a bracket or two per operand.

// --- lit wiring ---
// RUN: mkdir -p %t.d
// RUN: python3 %S/../../sema/scaling/gen_scaling.py and 2200 > %t.d/and.k
// RUN: ulimit -t 60; %kairo -c %t.d/and.k -o %t.and.o
// RUN: python3 %S/../../sema/scaling/gen_scaling.py or 2200 > %t.d/or.k
// RUN: ulimit -t 60; %kairo -c %t.d/or.k -o %t.or.o
// RUN: python3 %S/../../sema/scaling/gen_scaling.py bits 2200 > %t.d/bits.k
// RUN: ulimit -t 60; %kairo -c %t.d/bits.k -o %t.bits.o
// RUN: python3 %S/../../sema/scaling/gen_scaling.py narrow_bits 1200 > %t.d/narrow_bits.k
// RUN: ulimit -t 60; %kairo -c %t.d/narrow_bits.k -o %t.narrow_bits.o
// RUN: python3 %S/../../sema/scaling/gen_scaling.py byte_bits 1200 > %t.d/byte_bits.k
// RUN: ulimit -t 60; %kairo -c %t.d/byte_bits.k -o %t.byte_bits.o
// RUN: python3 %S/../../sema/scaling/gen_scaling.py floats 2200 > %t.d/floats.k
// RUN: ulimit -t 60; %kairo -c %t.d/floats.k -o %t.floats.o
