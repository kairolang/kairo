// An owning element frozen into an arena (Memory/ArenaCleanups.k, the path
// FrozenList::from_vec_owned takes), through its own Test(): strings moved
// in read back after their source vector is gone, a move-only element is
// built once and destroyed once, an empty source freezes to null, and a
// second run() destroys nothing.

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit ArenaCleanups | %FileCheck %s
// CHECK-NOT: {{^}}FAIL
// CHECK-NOT: ArenaCleanups:
// CHECK: ok ArenaCleanups
