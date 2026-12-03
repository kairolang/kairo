// A breakpoint on a function's `fn` line resolves inside that function, and
// a comment line or a line no code of its own implements gets no location:
// neither the enum's constructors nor the per-file helpers have rows there.
// The program is source_lines.k's; the line numbers below are its lines.

// --- lit wiring -----------------------------------------------------------
// Line 1 and 13 are comments, 17 a field of a struct after the enum (where
// the enum's constructor used to land), 21, 28, 33 and 48 the `fn` lines of
// a method, a nested module's function, a module function and a free one.
//
// REQUIRES: lldb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %S/source_lines.k -o %t.exe --cache-dir %t.cache
// RUN: %lldb -x -b -o 'breakpoint set -f source_lines.k -l 1 -m false' -o 'breakpoint set -f source_lines.k -l 13 -m false' -o 'breakpoint set -f source_lines.k -l 17 -m false' -o 'breakpoint set -f source_lines.k -l 21' -o 'breakpoint set -f source_lines.k -l 28' -o 'breakpoint set -f source_lines.k -l 33' -o 'breakpoint set -f source_lines.k -l 48' %t.exe | %FileCheck %s --check-prefix=WHERE
// RUN: %lldb -x -b -o 'breakpoint set -f source_lines.k -l 33' -o run -o 'bt 1' %t.exe | %FileCheck %s --check-prefix=STOP
//
// WHERE:      breakpoint set -f source_lines.k -l 1 -m false
// WHERE-NEXT: Breakpoint 1: no locations (pending).
// WHERE:      breakpoint set -f source_lines.k -l 13 -m false
// WHERE-NEXT: Breakpoint 2: no locations (pending).
// WHERE:      breakpoint set -f source_lines.k -l 17 -m false
// WHERE-NEXT: Breakpoint 3: no locations (pending).
// WHERE:      breakpoint set -f source_lines.k -l 21
// WHERE-NEXT: Breakpoint 4: where = {{[^ ]*}}manhattan{{.*}} at source_lines.k:2{{[12]}}:
// WHERE:      breakpoint set -f source_lines.k -l 28
// WHERE-NEXT: Breakpoint 5: where = {{[^ ]*}}deep_double{{.*}} at source_lines.k:{{28|29}}:
// WHERE:      breakpoint set -f source_lines.k -l 33
// WHERE-NEXT: Breakpoint 6: where = {{[^ ]*}}shallow_inc{{.*}} at source_lines.k:{{33|34}}:
// WHERE:      breakpoint set -f source_lines.k -l 48
// WHERE-NEXT: Breakpoint 7: where = {{[^ ]*}}pick_or{{.*}} at source_lines.k:{{48|49}}:
//
// STOP:       Breakpoint 1: where = {{[^ ]*}}shallow_inc
// STOP:       stop reason = breakpoint 1.1
// STOP:       frame #0: {{.*}}shallow_inc{{.*}} at source_lines.k:{{33|34}}:
// STOP-NOT:   Outcome
