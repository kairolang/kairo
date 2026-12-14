// runtime_os_hook_run.k on Windows (MinGW and MSVC): the OS layer's stack-limit hook
// reports the thread's reservation above its guard pages, so the main
// thread (the image's 8 MiB) and a sys::osthread thread (CreateThread's
// 8 MiB) take the stack for runtime arrays until the stack budget is spent.

// --- lit wiring -----------------------------------------------------------
// CHECK: main: {{5[6-9]|6[0-4]}} stack {{3[6-9]|4[0-4]}} heap true
// CHECK: thread: {{5[6-9]|6[0-4]}} stack {{3[6-9]|4[0-4]}} heap true
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/runtime_os_hook_run.k -o %t/hook.exe --cache-dir %t/c
// RUN: %wine %t/hook.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo --sys-dir %t/sys --target=x86_64-windows-msvc %S/runtime_os_hook_run.k -o %t/hook-msvc.exe --cache-dir %t/c %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %wine %t/hook-msvc.exe | %FileCheck %s %}
