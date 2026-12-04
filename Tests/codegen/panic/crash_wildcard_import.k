// The callee of crash!, todo! and unreachable! is the builtin crash_with
// even when a module imported with `*` declares a crash_with of its own
// (inputs/crash_wildcard_import): the program compiles, the imported
// function is never called, and the message and a newline reach stderr
// before SIGABRT (134).

// --- lit wiring ---
// RUN: rm -rf %t.d %t.crash.exe %t.todo.exe %t.unr.exe
// RUN: cd %S/inputs/crash_wildcard_import && %kairo app.k -DCRASH -o %t.crash.exe --cache-dir %t.d
// RUN: %t.crash.exe > %t.crash.out 2> %t.crash.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT0 --match-full-lines < %t.crash.out
// RUN: %FileCheck %s --check-prefix=CRASH --match-full-lines < %t.crash.err
// OUT0: twice 0
// OUT0-NOT: {{.*}}crash_with{{.*}}
// OUT0-NOT: not reached{{.*}}
// CRASH: crash beside a wildcard import
//
// RUN: cd %S/inputs/crash_wildcard_import && %kairo app.k -DTODO -o %t.todo.exe --cache-dir %t.d
// RUN: %t.todo.exe > %t.todo.out 2> %t.todo.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT1 --match-full-lines < %t.todo.out
// RUN: %FileCheck %s --check-prefix=TODO --match-full-lines < %t.todo.err
// OUT1: twice 2
// OUT1-NOT: {{.*}}crash_with{{.*}}
// OUT1-NOT: not reached{{.*}}
// TODO: todo beside a wildcard import
//
// RUN: cd %S/inputs/crash_wildcard_import && %kairo app.k -o %t.unr.exe --cache-dir %t.d
// RUN: %t.unr.exe > %t.unr.out 2> %t.unr.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT2 --match-full-lines < %t.unr.out
// RUN: %FileCheck %s --check-prefix=UNR --match-full-lines < %t.unr.err
// OUT2: twice 4
// OUT2-NOT: {{.*}}crash_with{{.*}}
// OUT2-NOT: not reached{{.*}}
// UNR: unreachable beside a wildcard import
