// args.h, which splits a loader's command line on targets with no OS, on the
// host (inputs/args_split.c). Built as C (nolibc_rt.c, free_start.c) and as
// C++ (the BIOS and virt start code).

// CHECK: args ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, kcc
// RUN: rm -f %t.c.exe %t.cc.exe
// RUN: %kcc -x c -Wall -Werror -I%S/../../Lib/os/include %S/inputs/args_split.c -o %t.c.exe
// RUN: %t.c.exe | %FileCheck %s
// RUN: %kcc -x c++ -Wall -Werror -I%S/../../Lib/os/include %S/inputs/args_split.c -o %t.cc.exe
// RUN: %t.cc.exe | %FileCheck %s
