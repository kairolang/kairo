# Tether

Tether is a compile-time proof engine. For every pointer dereference in the program, it attempts to prove that the access is safe. When it succeeds, no runtime code is emitted. When it can prove everything except one residual property, it emits the minimal runtime code required to discharge exactly that property and nothing else. When it cannot prove the access safe and no runtime check or code transformation can establish safety, it is a hard compile error.

The system is not a pointer tracker that decides where to insert checks. It is a proof engine that asks one question at every dereference:

> What is the strongest proof I have that this access is safe?

The answer to that question and only the answer determines what code is generated. Tether never asks "should I insert a check here." It asks "which proof obligations remain after static analysis," and emits code for the residual.

Tether operates on [safe pointers](../pointers.md#safe-pointers-t) (`*T`) only. [Raw pointers](../pointers.md#raw-pointers-unsafe-t) (`unsafe *T`) carry no obligations and are never analyzed. The programmer owns their correctness.

> [!WARNING]
> Tether's design and implementation are specified. It is implemented after the compiler stabilizes, and 0.5.0 is the target. Until then the compiler has no lifetime analysis, and move checking is already in place.
>
> This page describes the specified design and its target semantics. A separate formal paper will carry the full proofs; this page states the model and the obligations precisely enough to implement against, but is not itself the proof.

## In this section

- [Proof Model](proof-model.md): the dereference obligation, the proof lattice and the residual table.
- [Bounds and Provenance](bounds.md): pointer arithmetic, hoisting, provenance and epochs, interior pointers.
- [Ownership and Promotion](promotion.md): smart-pointer promotion and stack-pointer escapes.
- [Threading](threading.md): strict mode and the race-freedom rule set.
- [Tether Internals](internals.md): C/C++ interop, generic code, `.amt` summaries, soundness and testing.
- [Allocators](../allocators.md): global, scoped and freestanding allocators and the allocator interface.

---

## Destruction Timing

Where Tether places a value's destruction depends on whether the destructor is observable.

A destructor is **timing-insensitive** if and only if it does nothing but free memory the value owns and run destructors that are themselves timing-insensitive (fields, bases, owned pointees). Everything else is **observable**: a destructor that touches a global or `thread` variable, does I/O, takes or releases a lock, changes a reference count, calls C or C++, or calls any function not known to be timing-insensitive. This is a different property from being trivially destructible: a destructor with a body that only frees an owned buffer is not trivial, but it is timing-insensitive. In the rest of this section, "trivial" means timing-insensitive.

**Trivial destructors** (no observable side effect just memory to reclaim) run at **last use**. Tether places the `@destroy`/`@free` as early as the final use permits, since reclaiming memory after the last use is indistinguishable from reclaiming it at the scope brace:

```kairo
var *foo = @create SomeClass()    // trivial destructor
use(foo)
// @destroy foo inserted here
std::io::println(10)
```

**Non-trivial destructors** (a user-defined `op finally`, or any member with one file close, lock release, flush, disconnect) run at the **end of the owning binding's lexical scope**, in reverse declaration order. Tether does not move these to last use:

```kairo
fn example() {
    var *cfg = @create Config(8080)    // side-effecting destructor
    use(cfg)
    std::io::println(10)
}
// cfg's destructor runs here, at the brace not after use(cfg)
```

This is the "predictable from source" guarantee: any observable destructor side effect fires at the scope brace exactly as written. [`finally`](../../errors/panic.md#finally) blocks, lock guards, and [`NON_TRANSFER`](../ownership.md#non_transfer-types) scope guards depend on it.

**Shared objects** separate two events. The **refcount decrement** happens at each `Shared` binding's own scope boundary, in reverse declaration order. The **object destructor and deallocation** happen once, when the last live `Shared` reference's scope ends and the count reaches zero which is not necessarily the last-declared binding in any single scope. Reason about shared destruction as "when the final owner goes away," not "reverse declaration order of the binding in front of me." `Weak` scope exit does not touch the count; a `Weak` simply becomes invalid once the target is freed.

Arena memory is freed wholesale at scope end; see [Scoped allocator](../allocators.md#scoped-allocator).

---

## Copy Elision

For [COPY types](../ownership.md#copy-types), Tether may emit a move instead of a copy when it proves the source is unused after the transfer **and** the elision is unobservable. Elision means the source's destructor runs at the transfer point instead of at its own scope exit; Tether performs it only when the source's destructor is [timing-insensitive](#destruction-timing). A `Shared` source is never elided this way: its decrement can be the one that reaches zero and runs the pointee's destructor, so it counts as observable.

If the destructor has timing-sensitive side effects a flush, a lock release, a log line Tether does not elide. The copy is preserved and the source is destroyed at its lexical scope exit as written. Elision is silent precisely because it is only applied where it cannot be observed. The programmer neither opts in nor controls it, and it is never applied if the move constructor is deleted.

---

## What Tether Does Not Do

- **Garbage collection.** No tracing, no mark-and-sweep, no runtime collector. Reference counting for `Shared` is the only runtime ownership cost, and it exists only where multiple ownership is required.
- **Runtime borrow checking.** Aliasing is resolved at compile time. Tether does not insert runtime aliasing checks; it inserts bounds, epoch, and (for tainted residuals) access checks those are clause discharges, not borrow checks.
- **Lifetime annotations.** No `'a`-style parameters, no lifetime polymorphism. Whole-program analysis infers concrete lifetimes from usage.
- **Reference counting everywhere.** Single-owner pointers promote to `Unique` (no refcount); contained lifetimes are not promoted at all. Refcounting appears only under proven multiple ownership.
- **Cross-language analysis.** C++ is opaque beyond what a walk of a visible body establishes, and that result is an assumption, not a proof. Across the [FFI boundary](internals.md#cc-interop), Tether fails closed (taint inbound, epoch-freeze outbound) rather than guessing.

---

## Summary

The whole system, in one table maps each clause's residual to its response:

| Residual                                         | Response                                     | Tier |
|--------------------------------------------------|----------------------------------------------|------|
| bounds (range)                                   | hoisted/local check, both modes              | R    |
| formation range, unprovable                      | hoisted/local check at the arithmetic        | R    |
| formation outside `[base, base+count]` (static)  | compile error                                | N    |
| `<` across allocations / unprovable provenance   | compile error                                | N    |
| UAF (provenance intact)                          | epoch compare, both modes                    | R    |
| UAF (provenance lost)                            | hard error                                   | N    |
| nullability                                      | compile error, both modes                    | N    |
| ownership escape (heap-promotable)               | error with fix; applied under -ftether-writes | P    |
| stack escape (heap-promotable)                   | error with fix; applied under -ftether-writes | P    |
| stack escape (non-promotable)                    | hard error                                   | N    |
| scoped-allocator escape                          | hard error                                   | N    |
| opaque-container escape                          | hard error                                   | N    |
| iterator invalidation                            | hard error                                   | N    |
| moved-from use                                   | hard error                                   | N    |
| second writer to shared allocation               | hard error                                   | N    |
| access residual on shared *mutable* allocation   | hard error (strict mode)                     | N    |
| access residual on shared *read-only* allocation | normal Tier-R check                          | R    |
| reachable mutable allocation crosses into C/C++ unguarded | hard error, both modes (guard it or `unsafe`) | N |
| taint (provenance recoverable)                   | runtime check                                | R    |
| taint (provenance opaque)                        | hard error (demand `unsafe`)                 | N    |

| Type             | Tracked? | Promoted?                 | Escape                                                |
|------------------|----------|---------------------------|-------------------------------------------------------|
| Plain *T (stack) | Yes      | Only under -ftether-writes | Promotable: error with fix; else hard error |
| Plain *T (heap)  | Yes      | Only under -ftether-writes | Error with fix (annotate)                             |
| unsafe *T        | No       | Never                     | Programmer's problem                                  |
| [Scoped-alloc ptr](../allocators.md#scoped-allocator) | Yes      | Never                     | Always hard error                                     |
| Shared (thread)  | Yes      | n/a                       | One writer, or many `const` readers                   |
| FFI smart ptr    | Yes      | Mapped 1:1                | Type mismatch = error                                 |
| FFI raw ptr      | No       | Never                     | Tainted; requires unsafe/launder                      |

Tether proves every dereference safe statically when it can, and emits nothing. When only a checkable property remains, it emits the minimal check Tier R, the only runtime cost Tether adds without `-ftether-writes`. When safety needs a program change it is a hard error that shows the change, and `-ftether-writes` makes that change in the compiled program with a warning (Tier P), and when nothing can establish safety it is a hard error in every mode (Tier N).

## See also

- [Ownership](../ownership.md)
- [Pointers](../pointers.md)
- [Unsafe](../unsafe.md)
- [Concurrency](../concurrency.md)
- [Class Lifecycle](../../types/classes/lifecycle.md)

## Pages in this folder

- [Proof Model](proof-model.md): How Tether proves a dereference safe: the dereference obligation, the proof lattice, and the per-clause residual table.
- [Bounds and Provenance](bounds.md): Tether's bounds and use-after-free analysis: pointer arithmetic, hoisting, one-past-the-end, provenance and epochs, and interior pointers.
- [Ownership and Promotion](promotion.md): How Tether promotes heap pointers to std::Unique, std::Shared or std::Weak, and how stack-pointer escapes are reported and fixed.
- [Threading](threading.md): Tether's threading analysis: strict mode inside a task's extent, the race-freedom rule set, and sharing syntax for closures and async functions, analysis levels, and thread crossing through C and C++ calls.
- [Tether Internals](internals.md): Tether at the edges: C/C++ interop, generic code, .amt summaries, and soundness and testing.
