// RUN: rm -f %t.a64 %t.arm %t.x86 %t.rv
// RUN: %if run-aarch64-linux-musl %{ %kairo %S/run_value_forms.k -o %t.a64 --target=aarch64-linux-musl && %t.a64 | %FileCheck %S/run_value_forms.k %}
// RUN: %if run-armv7-linux-musl %{ %kairo %S/run_value_forms.k -o %t.arm --target=armv7-linux-musleabihf && %t.arm | %FileCheck %S/run_value_forms.k %}
// RUN: %if run-i686-linux-musl %{ %kairo %S/run_value_forms.k -o %t.x86 --target=i686-linux-musl && %t.x86 | %FileCheck %S/run_value_forms.k %}
// RUN: %if run-riscv64-linux-musl %{ %kairo %S/run_value_forms.k -o %t.rv --target=riscv64-linux-musl && %t.rv | %FileCheck %S/run_value_forms.k %}
//
// The run-time forms of run_value_forms.k give the same bits on every
// target that runs here: aarch64 with its own
// instructions, 32-bit ARM with NEON on the software paths (its float
// vector unit flushes subnormals), i686 and riscv64. Each runs under
// the host or qemu-user, where the run-<triple> feature says it can.
