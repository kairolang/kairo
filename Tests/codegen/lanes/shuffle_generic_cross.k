// RUN: rm -f %t.a64 %t.arm %t.x86 %t.rv
// RUN: %if run-aarch64-linux-musl %{ %kairo %S/shuffle_generic.k -o %t.a64 --target=aarch64-linux-musl && %t.a64 | %FileCheck %S/shuffle_generic.k %}
// RUN: %if run-armv7-linux-musl %{ %kairo %S/shuffle_generic.k -o %t.arm --target=armv7-linux-musleabihf && %t.arm | %FileCheck %S/shuffle_generic.k %}
// RUN: %if run-i686-linux-musl %{ %kairo %S/shuffle_generic.k -o %t.x86 --target=i686-linux-musl && %t.x86 | %FileCheck %S/shuffle_generic.k %}
// RUN: %if run-riscv64-linux-musl %{ %kairo %S/shuffle_generic.k -o %t.rv --target=riscv64-linux-musl && %t.rv | %FileCheck %S/shuffle_generic.k %}
//
// The shuffle instances of shuffle_generic.k (type-parameter results and
// operands, value-parameter and mixed-type indices) give the same lanes on
// every target that runs here, each under the host or qemu-user where the
// run-<triple> feature says it can.
