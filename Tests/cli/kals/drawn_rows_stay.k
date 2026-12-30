// Code lenses and inlay hints stay on the screen while a buffer is typed into,
// also when its runs are slow. An editor may take every row away on an error, so
// a request for them waits for the run, and past a limit is answered from the last
// index: no answer is an error, and none has fewer rows than before the edit. A
// count that another file changed is told with a refresh. Driven by
// inputs/drawn_rows_stay.py over a scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/drawn_rows_stay.py %lsp_dev %kals 1 typing | %FileCheck %s --check-prefixes=OPEN,TYPING,END
// RUN: python3 %S/inputs/drawn_rows_stay.py %lsp_dev %kals 0 typing | %FileCheck %s --check-prefixes=OPEN,TYPING,END
// RUN: python3 %S/inputs/drawn_rows_stay.py %lsp_dev %kals 1 limit | %FileCheck %s --check-prefixes=OPEN,LIMIT,END
// RUN: python3 %S/inputs/drawn_rows_stay.py %lsp_dev %kals 0 limit | %FileCheck %s --check-prefixes=OPEN,LIMIT,END
// RUN: python3 %S/inputs/drawn_rows_stay.py %lsp_dev %kals 1 counts | %FileCheck %s --check-prefixes=OPEN,COUNTS,END
// RUN: python3 %S/inputs/drawn_rows_stay.py %lsp_dev %kals 0 counts | %FileCheck %s --check-prefixes=OPEN,COUNTS,END
// OPEN: open: 3 lenses, 4 hints
// TYPING-NEXT: 20 quick edits: 40 answers, 0 open, nothing lost
// TYPING-NEXT: errors shown: 0
// TYPING-NEXT: half a signature: {{\[\['pub fn healt', 'pub fn typin', 'pub fn below'\]\]}}
// TYPING-NEXT: half a signature: 2 answers, 0 open, nothing lost
// TYPING-NEXT: whole again: 2 answers, 0 open, nothing lost
// LIMIT-NEXT: waited for the limit and not for the run: True
// LIMIT-NEXT: a line above: {{\[\['pub fn healt', 'pub fn typin', 'pub fn below'\]\]}}
// LIMIT-NEXT: a line above: 2 answers, 0 open, nothing lost
// COUNTS-NEXT: a run that changes no count asks for no refresh: True
// COUNTS-NEXT: one that does asks for one: True
// COUNTS-NEXT: and the count is new: {{\[\['0 references', '1 reference', '3 references'\]\]}}
// COUNTS-NEXT: an edit of the file itself asks for none: True
// END-NEXT: clean shutdown: yes
