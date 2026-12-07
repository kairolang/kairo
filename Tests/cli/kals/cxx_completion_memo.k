// A C++ namespace's list is cut (it holds hundreds of names) and marked
// incomplete, so an editor asks again at each letter of the word after it.
// The word under the cursor is replaced by the marker, so every such ask is
// of the same marked buffer: it is answered from the last compiler answer
// (`how` memo), cut and ordered for the new word and given the new range,
// and its items are the ones a fresh answer has. A member of a C++ value
// the same. Not from the memo: an edit elsewhere in the buffer, a change of
// another buffer, a file changed on disk. Both compiler paths: the live
// worker (index path on, which leaves C++ to the compiler) and a process
// per request. Driven by inputs/cxx_completion_memo.py over a scripted LSP
// session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/cxx_completion_memo.py %lsp_dev %kals | %FileCheck %s
// CHECK: live settled: yes
// CHECK-NEXT: live fresh ve how: live cut: True has vector: True
// CHECK-NEXT: live empty word how: memo count: 200 cut: True ranges: [(14, 14)]
// CHECK-NEXT: live ve again how: memo same as fresh: yes ranges: [(14, 16)]
// CHECK-NEXT: live str how: memo
// CHECK-NEXT: live str has: ['string', 'strong_ordering']
// CHECK-NEXT: live str prefix first: yes
// CHECK-NEXT: live str cut: True
// CHECK-NEXT: live str ranges: [(14, 17)]
// CHECK-NEXT: live v. how: live has: ['push_back', 'size']
// CHECK-NEXT: live v.pu how: memo
// CHECK-NEXT: live v.pu has: ['pop_back', 'push_back']
// CHECK-NEXT: live v.pu cut: False
// CHECK-NEXT: live v.pu ranges: [(6, 8)]
// CHECK-NEXT: live edited above how: live has push_back: True
// CHECK-NEXT: live back how: live
// CHECK-NEXT: live other buffer changed how: live has push_back: True
// CHECK-NEXT: live asked again how: memo
// CHECK-NEXT: live disk changed how: live has push_back: True
// CHECK-NEXT: live clean shutdown: yes
// CHECK-NEXT: run fresh ve how: run cut: True has vector: True
// CHECK-NEXT: run empty word how: memo count: 200 cut: True ranges: [(14, 14)]
// CHECK-NEXT: run ve again how: memo same as fresh: yes ranges: [(14, 16)]
// CHECK-NEXT: run str how: memo
// CHECK-NEXT: run str has: ['string', 'strong_ordering']
// CHECK-NEXT: run str prefix first: yes
// CHECK-NEXT: run str cut: True
// CHECK-NEXT: run str ranges: [(14, 17)]
// CHECK-NEXT: run v. how: run has: ['push_back', 'size']
// CHECK-NEXT: run v.pu how: memo
// CHECK-NEXT: run v.pu has: ['pop_back', 'push_back']
// CHECK-NEXT: run v.pu cut: False
// CHECK-NEXT: run v.pu ranges: [(6, 8)]
// CHECK-NEXT: run edited above how: run has push_back: True
// CHECK-NEXT: run back how: run
// CHECK-NEXT: run other buffer changed how: run has push_back: True
// CHECK-NEXT: run asked again how: memo
// CHECK-NEXT: run disk changed how: run has push_back: True
// CHECK-NEXT: run clean shutdown: yes

// the live index worker is started by kals_child_spawn, which Windows does not have yet
// (Analyzer/kals_io.h): there kals answers by a process per request, `how: run`
// XFAIL: host-windows
