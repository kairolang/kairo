// The node types and registry entries that own heap memory (every
// FFILinkage decl, ImportDecl, ModuleDecl, InstanceEntry, ConformanceRow)
// register their destructors when an arena builds them
// (ArenaCleanups::make), a node that owns nothing registers none, and
// run() destroys each registered object once: the InstantiationRegistry
// module's own Test().

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit ArenaHeapOwners | %FileCheck %s
// CHECK-NOT: {{^}}FAIL
// CHECK-NOT: ArenaHeapOwners:
// CHECK: ok ArenaHeapOwners
