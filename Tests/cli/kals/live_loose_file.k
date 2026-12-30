// A file that no project lists gets a live worker once a run of it was slow: a
// later edit re-checks the file and, for the 'extend' in it, the file of the
// extended type. Its errors are those of a whole check (KALS_LIVE_CHECK=0). The
// worker ends when the buffer is closed. Where the whole graph is due for an
// edit, the edited file is published first.
// Driven by inputs/live_loose_file.py over a scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// the live index worker is started by kals_child_spawn, which Windows does not have yet
// XFAIL: host-windows
// RUN: python3 %S/inputs/live_loose_file.py %lsp_dev %kals | %FileCheck %s
// CHECK: first run: process
// CHECK-NEXT: extension body: refresh, 2 files
// CHECK-NEXT: broken body: refresh, 2 files
// CHECK-NEXT: same errors as a whole check: yes
// CHECK-NEXT: mended body: refresh, 2 files
// CHECK-NEXT: whole check due: refresh with files pending, then full
// CHECK-NEXT: worker after the close: none
// CHECK-NEXT: clean shutdown: yes
