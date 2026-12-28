// Lib/rt/panic_sites.c under shared libraries that come and go: four threads
// each load and unload a library with a panic site table while four others
// look sites up. A table leaves the list before dlclose unmaps it, and no walk
// is in it when it does. ThreadSanitizer reports nothing and nothing reads
// unmapped memory. glibc alone unmaps a library here: musl keeps every one.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, tsan-runtime, run-x86_64-linux-gnu
// DEFINE: %{cc} = %kcc --target=x86_64-linux-gnu -O1 -g -fsanitize=thread -Xkairo --sanitizer-runtime-dir=%sanitizer_rt
// DEFINE: %{rt} = %S/../../../Lib/rt/panic_sites.c
// DEFINE: %{in} = %S/../rt_checks/inputs
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %{cc} -fPIC -shared -DLIB=1 %{in}/sites_lib.c %{rt} -o %t.d/lib1.so
// RUN: %{cc} -fPIC -shared -DLIB=2 %{in}/sites_lib.c %{rt} -o %t.d/lib2.so
// RUN: %{cc} -fPIC -shared -DLIB=3 %{in}/sites_lib.c %{rt} -o %t.d/lib3.so
// RUN: %{cc} -fPIC -shared -DLIB=4 %{in}/sites_lib.c %{rt} -o %t.d/lib4.so
// RUN: %{cc} -fPIC -shared -DLIB=9 %{in}/sites_lib.c %{rt} -o %t.d/lib9.so
// RUN: %{cc} %{in}/sites_stress.c %{rt} %t.d/lib9.so -o %t.exe
// RUN: %t.exe %t.d/lib1.so %t.d/lib2.so %t.d/lib3.so %t.d/lib4.so > %t.d/out.txt 2>&1
// RUN: %FileCheck %s --implicit-check-not=ThreadSanitizer < %t.d/out.txt
// CHECK: loaded: lib1.k:1:2
// CHECK-NEXT: unloaded: gone
// CHECK-NEXT: stress: ok
