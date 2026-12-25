// callee_destroys.k with -finfer-purity: a function that only reads a
// by-value relocatable parameter destroys it, so it is not inferred `const`,
// and each call releases its value.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe %t.unwind.exe
// RUN: %kairo %S/callee_destroys.k -finfer-purity -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %S/callee_destroys.k --check-prefix=OUT --match-full-lines
// RUN: %kairo %S/callee_destroys.k -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %S/callee_destroys.k --check-prefix=OUT --match-full-lines
// RUN: %kairo %S/callee_destroys.k -finfer-purity -funwind -o %t.unwind.exe --cache-dir %t.d/unwind
// RUN: %t.unwind.exe | %FileCheck %S/callee_destroys.k --check-prefix=OUT --match-full-lines
// RUN: %kairo %S/callee_destroys.k -finfer-purity --print-ir-no-deps | %FileCheck %S/callee_destroys.k --check-prefix=CXX
