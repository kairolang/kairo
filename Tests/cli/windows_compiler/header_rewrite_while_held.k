// A C header of 16 KiB or more that a live session has read can be rewritten
// while the session holds it, on Windows. clang's MemoryBuffer would map such
// a file, and a file with a mapped view cannot be overwritten there; the
// compiler hands clang a file system that reads every file instead
// (Compiler/Native/UnmappedFS.hh). --incr-replay edits the header in place
// between steps, as an editor saving it during a long compile or a language
// server session does, and every step equals a fresh run
// (Scripts/incr_replay_check.py).
//
// The header is padded past 16 KiB to a size that is not a page multiple:
// below that, or at a page multiple, MemoryBuffer reads it anyway.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: windows-kairo
// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/hdr %t.d/p/s
// RUN: python3 -c "import sys; open(sys.argv[1], 'a').write('/* padding */\n' * 1500)" %t.d/p/s/hdr.h
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %win_kairo --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --script %S/inputs/hdr.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS
// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 header: full (a C or C++ header) {{.*}} ok
// CHECK: step 2 header_again: full (a C or C++ header) {{.*}} ok
// CHECK: modes: full 3; 3 steps
