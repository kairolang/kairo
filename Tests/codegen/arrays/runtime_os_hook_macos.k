// runtime_os_hook_run.k linked for macOS: the definition of the stack-limit
// hook the link keeps is the OS layer's, which asks libpthread for the
// thread's stack (three calls), not the weak default every Kairo object
// carries, which only answers false. Linked, not run.

// --- lit wiring -----------------------------------------------------------
// X86-LABEL: <___kairo_stack_query>:
// X86-COUNT-3: callq{{[[:space:]]+}}0x
// ARM-LABEL: <___kairo_stack_query>:
// ARM-COUNT-3: bl{{[[:space:]]+}}0x
// REQUIRES: shell, llvm-objdump, sysroot-x86_64-macosx, sysroot-arm64-macosx
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-apple-macosx %S/runtime_os_hook_run.k -o %t/x86.exe --cache-dir %t/c
// RUN: %objdump -d --no-show-raw-insn --disassemble-symbols=___kairo_stack_query %t/x86.exe | %FileCheck %s --check-prefix=X86
// RUN: %kairo --sys-dir %t/sys --target=arm64-apple-macosx %S/runtime_os_hook_run.k -o %t/arm.exe --cache-dir %t/c
// RUN: %objdump -d --no-show-raw-insn --disassemble-symbols=___kairo_stack_query %t/arm.exe | %FileCheck %s --check-prefix=ARM
