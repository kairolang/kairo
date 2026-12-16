# Memory & concurrency

- [Pointers & Raw Pointers](pointers.md): Pointers in Kairo: safe and unsafe raw pointers, null semantics, pointer arithmetic, smart pointer promotion, void and double pointers, and safety rules.
- [Ownership](ownership.md): Transfer semantics, pointer aliasing, closure captures, and destruction order in Kairo's ownership model.
- [Moves](moves.md): Moves in Kairo: move-only types as affine types, what the move checker catches and what it does not, and destructive moves.
- [Tether](tether/README.md): Tether, Kairo's compile-time proof engine for pointer safety: bounds, provenance, lifetime, ownership and data-race freedom proved over the whole program.
  - [Proof Model](tether/proof-model.md): How Tether proves a dereference safe: the dereference obligation, the proof lattice, and the per-clause residual table.
  - [Bounds and Provenance](tether/bounds.md): Tether's bounds and use-after-free analysis: pointer arithmetic, hoisting, one-past-the-end, provenance and epochs, and interior pointers.
  - [Ownership and Promotion](tether/promotion.md): How Tether promotes heap pointers to std::Unique, std::Shared or std::Weak, and how stack-pointer escapes are reported and fixed.
  - [Threading](tether/threading.md): Tether's threading analysis: strict mode inside a task's extent, the race-freedom rule set, and sharing syntax for closures and async functions, analysis levels, and thread crossing through C and C++ calls.
  - [Tether Internals](tether/internals.md): Tether at the edges: C/C++ interop, generic code, .amt summaries, and soundness and testing.
- [Allocators](allocators.md): Global, scoped and freestanding allocators in Kairo, the static Allocator interface, and how allocators meet C++.
- [Unsafe](unsafe.md): Unsafe blocks, unsafe pointers, unsafe functions, Tether suspension, forget, and the safety boundary model in Kairo.
- [Concurrency](concurrency.md): Async/await, spawn, yield, coroutines, atomic types, thread-local storage, and synchronization primitives in Kairo.
