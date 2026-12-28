// A buffer that does not parse is held back: each live worker whose graph has
// the file keeps the last text of it that parsed. Two entries whose graphs hold
// the file each have a worker, and both keep that text, whichever of them
// indexed it last: neither goes back to the text on the disk, whose signature
// the importers do not fit. Driven by inputs/held_text_two_entries.py over a
// scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/held_text_two_entries.py %lsp_dev %kals | %FileCheck %s
// CHECK: the disk's text, errors: one.k 1, two.k 1
// CHECK-NEXT: the buffer's, errors: one.k 0, two.k 0
// CHECK-NEXT: a line that does not parse, errors: one.k 0, two.k 0
// CHECK-NEXT: another, errors: one.k 0, two.k 0
// CHECK-NEXT: it parses again, errors: one.k 0, two.k 0
// CHECK-NEXT: clean shutdown: yes
