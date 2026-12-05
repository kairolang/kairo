// inputs/calls.k (one call from each std::os::windows group) links for every
// Windows SDK target with no -l: the shim's #pragma comment(lib) names
// ws2_32, synchronization, bcrypt and ntdll in the object file.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-i686-windows-msvc, sysroot-aarch64-windows-msvc
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/inputs/calls.k --target=x86_64-windows-msvc -o %t/x86_64.exe --cache-dir %t/c1
// RUN: %kairo %S/inputs/calls.k --target=i686-windows-msvc -o %t/i686.exe --cache-dir %t/c2
// RUN: %kairo %S/inputs/calls.k --target=aarch64-windows-msvc -o %t/aarch64.exe --cache-dir %t/c3
