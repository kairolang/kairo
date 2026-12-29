// Scripts/release.py dist packages no target whose cross LLVM was built from another
// fork commit than the tree pins: it names each such target with the commit it
// has, and the command that builds them again. A tree that does not say its
// commit is refused too. inputs/dist_stale_llvm/check.py asks the rule about
// fake cross trees; nothing is built

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 -B %S/inputs/dist_stale_llvm/check.py %S/../../.. %t.d | %FileCheck %s --match-full-lines
// CHECK:      at the pin: ''
// CHECK-NEXT: one behind: 'the tree pins a47beecca719, built are i686-windows-gnu at 8f7e268535dd; run python3 Scripts/llvm.py cross i686-windows-gnu'
// CHECK-NEXT: two: 'the tree pins a47beecca719, built are i686-windows-gnu at 8f7e268535dd, riscv64-linux-musl at an unknown commit; run python3 Scripts/llvm.py cross i686-windows-gnu riscv64-linux-musl'
// CHECK-NEXT: no pin: 'git does not say which fork commit Lib/llvm-runtimes pins'
