// Moves of an ArenaList (Memory/ArenaList.k), through its own Test(): a
// list that owns its arena keeps owning it after a return, a push into a
// growing vector, an assignment and a hand-off through a pointer. Each moved
// list grows afterwards, every element is destroyed once (a source that is
// still destroyed destroys nothing), and destroy() releases the arena the
// moved list holds. A list over a borrowed arena keeps it.

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit ArenaList | %FileCheck %s
// CHECK-NOT: {{^}}ArenaList:
// CHECK: ok ArenaList
