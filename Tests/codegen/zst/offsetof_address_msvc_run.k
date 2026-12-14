// offsetof_address_run.k for the MSVC ABI, run under Wine: the backend
// lays out `[[msvc::no_unique_address]]` members by MSVC's rules there,
// and the offsets and addresses still agree.
// REQUIRES: wine, sysroot-x86_64-windows-msvc

// --- lit wiring ---
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/offsetof_address_run.k --target=x86_64-windows-msvc -o %t/offsetof.exe --cache-dir %t/c
// RUN: %wine %t/offsetof.exe
