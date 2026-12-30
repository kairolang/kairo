// build.py links LLVM from the ready archives (Scripts/llvm.py fast) when they
// are there and their STAMP fits the tree: the same fork commit, target, flags
// and clang, every archive whole, and the bitcode archives the ones they were
// made from. Anything else is one warning line and a link from the bitcode, or
// an error where the tree holds no bitcode. --fast-llvm makes the set first,
// --no-fast-llvm links the bitcode. Every member of a new set must be machine
// code, two members of one name both stay, and a failed run keeps the old set.
// inputs/build_fast_llvm/check.py runs it on fake archives with a fake clang

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 -B %S/inputs/build_fast_llvm/check.py %S/../../.. %t.d 2>&1 | %FileCheck %s
// CHECK: {{^}}no set: bitcode
// CHECK-NEXT: no set, printing: bitcode
// CHECK-NEXT: asked for: fast
// CHECK-NEXT: fits: '' left over: ['fast', 'llvm']
// CHECK-NEXT: libLLVMCore.a [('0000_Core.cpp.o', b'\x7fELFcore'), ('0001_AVeryLongMemberName.cpp.o', b'\x7fELFlong1')]
// CHECK-NEXT: libclangCodeGen.a [('0000_ARM.cpp.o', b'\x7fELFabi'), ('0001_ARM.cpp.o', b'\x7fELFtarget'), ('0002_blake3.S.o', b'\x7fELFasm')]
// CHECK-NEXT: plain: fast
// CHECK-NEXT: refused: bitcode
// CHECK-NEXT: commit: was made from LLVM 000000000000, the tree is at d8c5fb3d2479
// CHECK-NEXT: triple: is for aarch64-linux-musl
// CHECK-NEXT: flags: was made with other flags
// CHECK-NEXT: clang: was made by another clang
// CHECK-NEXT: no json: has no readable STAMP
// CHECK-NEXT: cut short: [build] warning: the ready LLVM for x86_64-linux-musl is incomplete (libLLVMCore.a); linking the bitcode instead (--fast-llvm makes it again)
// CHECK-NEXT: {{^}}bitcode
// CHECK-NEXT: rebuilt LLVM: does not match the LLVM build beside it
// CHECK-NEXT: made again: fast
// CHECK-NEXT: ready alone: fast
// CHECK-NEXT: ready alone, refused: build.py: error: --no-fast-llvm: {{.*}} holds the ready archives alone; build the LLVM: python3 Scripts/llvm.py cross x86_64-linux-musl
// CHECK-NEXT: stopped
// CHECK-NEXT: ready alone, does not fit: build.py: error: the ready LLVM for x86_64-linux-musl was made from LLVM 000000000000, the tree is at d8c5fb3d2479, and {{.*}} holds no other
// CHECK-NEXT: stopped
// CHECK-NEXT: bitcode left in: [fast-llvm] error: libLLVMCore.a: 0000_Core.cpp.o is not machine code, so nothing was kept
// CHECK-NEXT: stopped
// CHECK-NEXT: kept: True left over: ['fast', 'llvm']
