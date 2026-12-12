// fdt_hz.h reads the counter's rate from a device tree the start code did not
// make: firmware's on UEFI, the loader's on the virt board. It gives the rate
// of a sound tree and 0 for a blob whose header, blocks, tokens, names or
// values do not fit inside it, the same as a tree with no rate. Built as C
// (uefi_rt.c includes it) and as C++ (virt_start.cc does).

// CHECK: fdt ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -f %t.c.exe %t.cc.exe
// RUN: %kcc -x c -Wall -Werror -I%S/../../../Lib/os/include %S/inputs/fdt_hz_blobs.c -o %t.c.exe
// RUN: %t.c.exe | %FileCheck %s
// RUN: %kcc -x c++ -Wall -Werror -I%S/../../../Lib/os/include %S/inputs/fdt_hz_blobs.c -o %t.cc.exe
// RUN: %t.cc.exe | %FileCheck %s
