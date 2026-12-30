// A C++ program that has a Kairo shared library and its written header, and no
// Kairo file, uses the values the library returns: what the header's inline
// code reads or calls is in the program or exported by the library.
//
// A call of a library function that keeps more registers than the C convention
// loads its target from the GOT: a lazy entry's first call saves only the C
// convention's

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kairo %S/inputs/shared_header_only/kit.k -I %S/inputs/shared_header_only --shared -o libkit.so --emit-headers h --cache-dir c
// RUN: %kcc -O0 %S/inputs/shared_header_only/host.cpp -Ih -L. -lkit -Wl,-rpath,%t.d -o plain
// RUN: ./plain | %FileCheck %s --match-full-lines
// RUN: %kcc -O2 %S/inputs/shared_header_only/host.cpp -Ih -L. -lkit -Wl,-rpath,%t.d -o optimized
// RUN: ./optimized | %FileCheck %s --match-full-lines
// RUN: %kcc -O2 %S/inputs/shared_header_only/whole.cpp -o whole
// RUN: ./whole | %FileCheck %s --match-full-lines
// CHECK:      hello 5
// CHECK-NEXT: a string that is longer than any inline buffer could hold 57
// CHECK-NEXT: 57
// CHECK-NEXT: empty 0
// CHECK-NEXT: made here 9
// CHECK-NEXT: 6 3
// CHECK-NEXT: a third word that does not fit in place
// CHECK-NEXT: 70
// CHECK-NEXT: found, none
// CHECK-NEXT: hello made here, 30

// RUN: %if sysroot-x86_64-linux-gnu %{ %kcc --target=x86_64-linux-gnu -O2 -fPIC -S %S/inputs/shared_header_only/host.cpp -Ih -o apart.s %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %FileCheck %s --check-prefix=APART --input-file=apart.s %}
// APART-NOT: call{{.*}}promote_{{.*}}@PLT
// APART:     promote_{{.*}}@GOTPCREL
