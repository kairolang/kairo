// dropped_pure_call.k with -finfer-purity: a call that drops the result of a
// function with an inferred attribute does not warn either.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %S/dropped_pure_call.k -finfer-purity -I %S/inputs/dropped_call -o %t.exe > %t.log 2>&1 || { cat %t.log; false; }
// RUN: %FileCheck %S/dropped_pure_call.k --implicit-check-not="warning [" < %t.log
// RUN: %t.exe
