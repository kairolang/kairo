// A generic body written in another file is walked in each TU that writes
// it: its own file's TU and every TU that instantiates it. The call the
// hidden --test-sema-agreement-swap=chosen:other makes a disagreement is
// re-pointed at `other` in the TU whose instance runs, so the program runs
// Kairo's choice with the interface PCH on and off, and I012W says so.
//
// inputs/pch: util.k has `fn <T> twice` calling `chosen`; main.k calls
// twice<i32>(1) + plain(0). Kairo's choice returns other(2) = 102, clang's
// chosen(2) = 3.
//
// inputs/cross_cap: main.k's TU re-points many.k's eight calls first and
// stops searching (at most 8 searches per file), so twice's call is left
// there while util.k's TU re-points its own copy. I012W says the call was
// left, as main's object runs clang's choice: 8 * 100 + 3 + 100 - 908 = -5.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
//
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/pch %t.d/s
// RUN: rm -f %t.exe
// RUN: %kairo_bin -I %t.d/s %t.d/s/main.k -o %t.exe -fsema-agreement --interface-pch=off --cache-dir %t.d/c1 --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=FIXED
// RUN: %t.exe; test $? -eq 102
// RUN: rm -f %t.exe
// RUN: %kairo_bin -I %t.d/s %t.d/s/main.k -o %t.exe -fsema-agreement --interface-pch=on --cache-dir %t.d/c2 --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=FIXED
// RUN: %t.exe; test $? -eq 102
// FIXED: [I012W] internal: clang resolved this call to 'util::chosen(int)', but Kairo's Sema chose 'other'
// FIXED: the call now goes to the declaration Kairo chose
// FIXED-NOT: left as clang resolved it
//
// Repair off: clang's choice runs in both modes, and the label says so.
// RUN: rm -f %t.exe
// RUN: %kairo_bin -I %t.d/s %t.d/s/main.k -o %t.exe -fsema-agreement -fno-sema-agreement-repair --interface-pch=off --cache-dir %t.d/c3 --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=LEFT
// RUN: %t.exe; test $? -eq 3
// LEFT: left as clang resolved it (-fno-sema-agreement-repair)
// LEFT-NOT: now goes
//
// RUN: rm -rf %t.c && mkdir -p %t.c && cp -r %S/inputs/cross_cap %t.c/s && cp %S/inputs/pch/util.k %t.c/s/
// RUN: rm -f %t.exe
// RUN: %kairo_bin -I %t.c/s %t.c/s/main.k -o %t.exe -fsema-agreement --interface-pch=off --cache-dir %t.c/c --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s --check-prefix=CAP
// RUN: %t.exe; test $? -eq 251
// CAP: util.k:7:40
// CAP-NOT: now goes
// CAP: left as clang resolved it: Kairo's declaration is searched for at most 8 times per file
