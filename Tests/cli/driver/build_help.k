// build.py --help shows the options that build the toolchain and fits one screen; --help-dev shows
// every option the parser takes. A missing seed, submodule or Python version is named together with
// what supplies it

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 -B %S/inputs/build_help/check.py %S/../../.. %t.d | %FileCheck %s
// CHECK:      help fits one screen: True
// CHECK-NEXT: help names --print-jobs: False
// CHECK-NEXT: full help keeps the short help's options: True
// CHECK-NEXT: options without an entry in the full help: []
// CHECK-NEXT: no Kairo compiler to build with. Install the last release so that `kairo` is on PATH:
// CHECK-NEXT: {{curl -fsSL https://www.kairolang.org/install.sh \| sh|irm https://www.kairolang.org/install.ps1 \| iex}}
// CHECK-NEXT: or name one with --kairo
// CHECK-NEXT: Lib/llvm-runtimes and Lib/rt/mimalloc are not checked out: python3 Scripts/ci.py submodules Lib/llvm-runtimes Lib/rt/mimalloc
// CHECK-NEXT: Python 3.11 or newer is needed, this is 3.{{[0-9.]+}}
