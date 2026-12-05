// An arena reset runs no destructor, so a node class (or an arena-built
// registry entry) holding a string, a list, a map or a member with a
// destructor must derive HeapOwner, which makes ArenaCleanups::make
// register its destructor, and a FrozenList of owning elements must be
// frozen with from_vec_owned. Scripts/check_arena_owning.py reads every
// class of Compiler/ and fails a node class that owns heap memory and
// derives no HeapOwner, so an owning field added to a node fails here
// instead of leaking on every reparse.
//
// RUN: python3 %S/../../../Scripts/check_arena_owning.py | %FileCheck %s
// CHECK-NOT: derives no HeapOwner
// CHECK-NOT: nothing freezes with from_vec_owned
// CHECK: 0 missing
