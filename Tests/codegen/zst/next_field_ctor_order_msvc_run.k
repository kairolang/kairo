// next_field_ctor_order_run.k for the MSVC ABI, run under Wine: the backend
// lays out the same order by MSVC's rules for a zero-sized member.
// REQUIRES: wine, sysroot-x86_64-windows-msvc

// --- lit wiring ---
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/next_field_ctor_order_run.k --target=x86_64-windows-msvc -o %t/order.exe --cache-dir %t/c
// RUN: %wine %t/order.exe
