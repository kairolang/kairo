// A C++ host over Kairo shared libraries looks panic sites up while other
// threads load and unload libraries: every lookup answers.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cp %S/inputs/unload_lib.k %t.d/libhost.k && cp %S/inputs/unload_lib.k %t.d/liboth.k
// RUN: cd %t.d && %kairo libhost.k --target=x86_64-linux-gnu --shared -o libhost.so --emit-headers h
// RUN: %kairo %t.d/liboth.k --target=x86_64-linux-gnu --shared -o %t.d/liboth.so
// RUN: for i in 1 2 3 4 5 6 7 8; do cp %t.d/liboth.so %t.d/other$i.so; done
// RUN: %kcc --target=x86_64-linux-gnu -std=c++20 -I %t.d/h %S/inputs/unload_host.cc -L %t.d -lhost -lpthread -ldl -Wl,-rpath,%t.d -o %t.d/app
// RUN: timeout 60 %t.d/app %t.d/other1.so %t.d/other2.so %t.d/other3.so %t.d/other4.so %t.d/other5.so %t.d/other6.so %t.d/other7.so %t.d/other8.so > %t.d/out
// RUN: %FileCheck %s < %t.d/out
//
// CHECK: loads yes reads yes bad 0
