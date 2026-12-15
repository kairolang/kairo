// `alloc_init<T>` of a type that owns heap memory (a string, a list) puts it
// in an arena whose reset runs no destructor, so the heap block leaks once
// per reparse. Such a value is kept by an owner that destroys it (the
// identifier table copies a synthesized spelling into storage it frees).
// Scripts/check_arena_owning.py fails an `alloc_init` of an owning type that
// is no HeapOwner class.
//
// RUN: python3 %S/../../../Scripts/check_arena_owning.py | %FileCheck %s
// CHECK-NOT: never destroys it
// CHECK: 0 missing
