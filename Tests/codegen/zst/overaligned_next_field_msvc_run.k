// overaligned_next_field_run.k and next_field_stamp_run.k for the MSVC ABI,
// run under Wine: a field after over-aligned zero-sized fields sits at its
// offsetof where the backend lays out `[[msvc::no_unique_address]]`
// members by MSVC's rules.
// REQUIRES: wine, sysroot-x86_64-windows-msvc

// --- lit wiring ---
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/overaligned_next_field_run.k --target=x86_64-windows-msvc -o %t/next.exe --cache-dir %t/c
// RUN: %wine %t/next.exe
// RUN: %kairo %S/next_field_stamp_run.k --target=x86_64-windows-msvc -o %t/stamp.exe --cache-dir %t/c
// RUN: %wine %t/stamp.exe
