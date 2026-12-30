// The ring of tasks behind each pool worker (Threading/PartitionQueue.k),
// through its own Test(): rings of 2, 8 and 16384 cells are filled, refuse one
// more task, and go round more than four times with the order kept, from
// position 0 and across the positions 2^63 and 2^64. Then two threads push
// 50000 tasks each while a third steals, and each producer's tasks come out
// once and in order.

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit PartitionQueue | %FileCheck %s
// CHECK-NOT: {{^}}FAIL
// CHECK-NOT: {{^}}PartitionQueue:
// CHECK: ok PartitionQueue
