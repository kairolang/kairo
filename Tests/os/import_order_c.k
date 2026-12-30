// RUN: %if sysroot-x86_64-freebsd %{ %kairo --type-check-only --target=x86_64-unknown-freebsd %S/import_order.k %}
// RUN: %if sysroot-aarch64-freebsd %{ %kairo --type-check-only --target=aarch64-unknown-freebsd %S/import_order.k %}
// RUN: %if sysroot-x86_64-netbsd %{ %kairo --type-check-only --target=x86_64-unknown-netbsd %S/import_order.k %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo --type-check-only --target=x86_64-windows-msvc %S/import_order.k %}
// RUN: %if sysroot-i686-windows-msvc %{ %kairo --type-check-only --target=i686-windows-msvc %S/import_order.k %}
// RUN: %if sysroot-aarch64-windows-msvc %{ %kairo --type-check-only --target=aarch64-windows-msvc %S/import_order.k %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo --type-check-only --target=x86_64-windows-gnu %S/import_order.k %}
// RUN: %if sysroot-i686-windows-gnu %{ %kairo --type-check-only --target=i686-windows-gnu %S/import_order.k %}
// RUN: %if sysroot-aarch64-windows-gnu %{ %kairo --type-check-only --target=aarch64-windows-gnu %S/import_order.k %}
// RUN: %if sysroot-armv7-windows-gnu %{ %kairo --type-check-only --target=armv7-windows-gnu %S/import_order.k %}
//
// More targets of import_order.k, in a file of their own: a target builds its
// sysroot on first use, and one test for all of them outlasts the time limit
// on a slow host
//
