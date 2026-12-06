// Incremental Sema on CRLF sources and a CRLF script (a Windows checkout):
// --incr-replay reads a script line without its `\r`, so step names and
// paths are the LF script's, and a `replace` takes the script's line breaks
// as CRLF in a CRLF file, so a multi-line <old> is found. The oracles edit
// the files keeping their line breaks: a CRLF file rewritten as LF would be
// a whole-file edit to every later run, and the plan would not agree.
// The inputs and the expected results are replay_free.k's and
// plan_oracle.k's, on CRLF copies.

// RUN: rm -rf %t.r && python3 %S/../../crlf_copy.py %S/inputs/free %t.r/p/s && python3 %S/../../crlf_copy.py %S/inputs/free.replay %t.r/free.replay
// RUN: env KAIRO_NO_CACHE=0 python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.r/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --overlay --script %t.r/free.replay --scratch %t.r/scratch | %FileCheck %s --check-prefix=REPLAY --implicit-check-not=DIFFERS
// REPLAY: step 6 witness_renamed: refresh {{.*}} ok
// REPLAY: modes: full 1, refresh 15; 16 steps

// RUN: rm -rf %t.o && python3 %S/../../crlf_copy.py %S/inputs/proj %t.o/proj
// RUN: env KAIRO_NO_CACHE=0 python3 %S/../../../Scripts/incr_oracle.py --kairo %kairo_bin --root %t.o/proj --scenarios %t.o/proj/scenarios.json --flag=--threads=2 --scratch %t.o/scratch --compiler-plan --only body_plain --only signature --only overload_unpicked | %FileCheck %s --check-prefix=PLAN --implicit-check-not=HOLE --implicit-check-not=UNEXPECTED --implicit-check-not=DIFFERS
// PLAN: body_plain 1 1 0 ok plan-agrees
// PLAN: signature {{.*}} ok plan-agrees
// PLAN: overload_unpicked 2 2 0 ok plan-agrees
