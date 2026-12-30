// A header a .k file imports, found only in a host system directory while an -I
// root lacks it (P012W), is reported once, at the import: a C++ file that includes
// the .k file reads the header again and adds no second report.
// NIX_CFLAGS_COMPILE's -isystem dir plays the host's /usr/include.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-glibc
// RUN: rm -rf %t && mkdir -p %t/host/vlib %t/root/vlib && cd %t
// RUN: printf '#pragma once\nstatic inline int vlib_v(void) { return 7; }\n' > %t/host/vlib/v.h
// RUN: printf 'ffi "c" import "vlib/v.h"\n\npub inline fn v() -> i32 {\n    return vlib_v()\n}\n' > %t/viak.k
// RUN: printf '#include "viak.k"\nint use() { return viak::v() + vlib_v(); }\n' > %t/use.cc
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.cc -I %t/root 2>&1 | %FileCheck %s --implicit-check-not=P012W --implicit-check-not=error
// CHECK: viak.k:1:16: warning [P012W]: 'vlib/v.h' was found only in the host's system directory
// CHECK: note [P012N]
