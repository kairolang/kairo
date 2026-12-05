// The per-list half of consistency.k: each file's Sema reads its own header
// list, so f2's BUF_SIZE! is the 64-byte branch and f1's the 16-byte one.
// The backend compiles every file against one merged header set in import
// graph order, where buf.h comes without BIG, so f2's `sizeof buf_t` is 16
// in the object code: Sema and the backend disagree about f2's struct, with
// or without a macro. Waits on the backend using each file's own headers.

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/consistency && %kairo main.k -o %t.exe -fno-shared-header-set
// RUN: %t.exe; test $? -eq 11
