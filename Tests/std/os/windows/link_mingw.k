// inputs/calls.k (one call from each std::os::windows group) links for every
// mingw-w64 target with no -l: a windows-gnu link names ws2_32,
// synchronization, bcrypt and ntdll itself, since mingw-w64's linker ignores
// the shim's #pragma comment(lib).

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-i686-windows-gnu, sysroot-aarch64-windows-gnu, sysroot-armv7-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/inputs/calls.k --target=x86_64-windows-gnu -o %t/x86_64.exe --cache-dir %t/c1
// RUN: %kairo %S/inputs/calls.k --target=i686-windows-gnu -o %t/i686.exe --cache-dir %t/c2
// RUN: %kairo %S/inputs/calls.k --target=aarch64-windows-gnu -o %t/aarch64.exe --cache-dir %t/c3
// RUN: %kairo %S/inputs/calls.k --target=armv7-windows-gnu -o %t/armv7.exe --cache-dir %t/c4
