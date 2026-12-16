# Threading

Kairo owns its threading runtime. All [concurrency](../concurrency.md) in Kairo code flows through `spawn`, and **only functions marked `async` may be spawned**. `spawn f(args)` starts the task and returns its future; `await` on that future is the join point. A spawned task whose future is never awaited is **detached**. (`thread` on a variable is the [thread-local storage class](../../basics/variables.md#thread-local-variables); the `thread work()` expression is rejected with SC116E, see the [status page](https://www.kairolang.org/docs/status/).)

This is what makes static race-freedom tractable. Within Kairo code, every concurrent edge is a syntactic `spawn` site, so Tether knows exactly where every thread boundary Kairo creates is. That is the precondition for proving the absence of races rather than checking for them at runtime.

> [!NOTE]
> The synchronization primitives that establish happens-before depend on Kairo's concurrency runtime, which is not yet finalized. The
> **analysis shape below is fixed**; the runtime seam is marked where it occurs. A synchronization primitive, when it lands, is anything that injects a happens-before edge Tether can observe; crossing one re-permits an otherwise-forbidden access.

## Analysis level: `@relaxed` and `@strict`

Every declaration is analyzed at one of two levels, set by a Tether-only attribute. The attributes change how Tether checks the declaration and nothing about how it is called, laid out or compiled. Both apply to any declaration: a function, a variable, a class.

- **`@relaxed`** is the default. Every epoch check runs (the Tier-R fallback is available), and multiple mutable aliases to one allocation are allowed wherever Tether proves them safe. There is no exclusivity check.
- **`@strict`** puts the declaration under [strict mode](#strict-mode): the allocations involved are shared allocations, the [rule set](#the-rule-set) applies, and there is no Tier-R fallback for shared mutable state. It also turns on exclusivity checking, below.

```kairo
@strict fn worker(state: *Queue) { }     // body analyzed in strict mode
@relaxed fn local_only(buf: *Buffer) { } // the default, written out
```

### Exclusivity under `@strict`

`@strict` on a variable borrow-checks that one variable. At any point it has either one mutable borrow or any number of const borrows, never both, and never two mutable borrows.

```kairo
@strict var total: i32 = 0
var a: *i32 = &total
var b: *i32 = &total   // error: second mutable borrow of `total` while `a` is live
*a = 1
```

`@strict` on a class, struct, enum or ADT applies the same rule to every method and field of the type. A self-referential pointer graph is rejected in a strict type:

```kairo
@strict class Node {
    var lhs: *Node   // error: a strict type cannot hold an aliasing pointer to itself
    var rhs: *Node
}
```

Such a structure needs a nullable (`*T?`), an owning container, or `unsafe`. `@relaxed` on a variable or a type is the opposite and the default: no exclusivity check, and mutable aliases are allowed wherever Tether proves them safe.

`async` implies `@strict`. It also changes the function's type so its result is a future the threading runtime can `spawn` and `await`. `@strict` is the first half without the second: the strict analysis with an ordinary signature.

Tether lowers a declaration from the default level to `@strict` on its own when it finds it can be reached from a thread Kairo did not create. An explicit `@relaxed` on the declaration opts out; see [Entry from C and C++](#entry-from-c-and-c). The declaration is not rejected for being suspect; it is checked at the stricter level, and only an actual violation of the rule set is an error.

## Entry from C and C++

Threads that C or C++ creates are invisible to Tether: `std::thread`, a thread pool, a networking library invoking a callback. Any Kairo function C++ can reach is therefore treated as **possibly entered from an unknown thread**. That covers:

- a function [exposed to C/C++](../../interop/exposing.md)
- a method that overrides a C++ virtual

For such an entry point, every global, `static`, and captured allocation it can reach is a shared allocation for the whole program, analyzed under the rules below with no `await` to end the extent. An explicit `@relaxed` on such a function is the alternative: it states that the function is only ever entered from one thread. Tether keeps it relaxed instead of lowering it to `@strict`. That contract is an assumption Tether cannot check: it is listed among the build's unchecked assumptions rather than proven.

### Callables and aliases passed into C and C++

A function value, closure, or pointer passed as an argument to a C or C++ call is a separate case, because Tether can often see the callee. The obligation is inverted: Tether does not try to detect that the callee starts a thread. It tries to prove the argument stays **thread-local** for that call, and treats everything it cannot prove as **crossing**.

Per argument that carries a callable or an alias:

1. **The callee has a summary** (an `.amt` entry, a shipped contract, or an annotation on the import): the summary decides.
2. **The callee's body is visible** (a header template, an inline function, a library built from source): Tether [walks it](internals.md#walking-a-c-body). The argument is thread-local if neither it nor anything loaded through it reaches a sink.
3. **The callee is only a declaration**: crossing.

`std::sort` with a comparator is thread-local by rule 2. `std::thread`, a thread pool's `enqueue`, and any callback registered with a precompiled library are crossing, by rule 2 or rule 3. No library is special-cased: known thread-creation functions only make the diagnostic more specific.

What crossing means:

| Argument | Effect |
|---|---|
| Function value or closure | Tether lowers it to `@strict` and analyzes its body in strict mode with no `await` to end the extent. Violations are the ordinary strict-mode errors, reported with the call that made the function cross. |
| Pointer to an allocation the caller can still reach | The allocation must be read-only for the rest of the program or guarded by a synchronization primitive. Otherwise it is a hard error; the call needs `unsafe`. |

A crossing verdict that is too conservative costs strictness, never soundness: a function checked `@strict` is still correct when it runs on the calling thread. To lift the verdict for a callee Tether cannot see, annotate the import as non-crossing. That is a stated contract Tether cannot check, recorded in the build's [unchecked assumptions](internals.md#unchecked-assumptions). A thread-local verdict reached by walking a C++ body is recorded there too.

## Strict mode

Between a `spawn` and its corresponding `await` (the task's **extent**), Tether enters a stricter analysis mode. Any allocation reachable by a pointer captured into the task is a **shared allocation** for that extent, and every access to it is analyzed under the rules below instead of the single-threaded rules.

The defining rule of strict mode: **Tier R collapses into Tier N for shared mutable allocations.** A runtime check reads metadata the allocation's size, its epoch tag and in a threaded extent that metadata can be mutated by another thread, so the check *itself* races. You cannot check your way to safety across threads. A clause that would fall back to a runtime check in single-threaded code must instead be proven statically for a shared mutable allocation, or it is a hard error.

The one exception: if a shared allocation is provably **read-only** for the entire extent (no task holds a mutating pointer to it), its metadata is stable, no thread writes it, and ordinary Tier-R checks on it are sound again. Tier R survives only on read-only shared state.

## The rule set

1. **Single writer per shared allocation.** Within an extent, at most one task may hold a *mutating* (`*T`, non-`const`) pointer to a given allocation. The second live writer main+task or task+task with no synchronization between them is a hard error. This is write-exclusivity across tasks: you may have one writer and nothing else, or many readers.

2. **Many readers OR one writer, across the boundary.** This is the single point where Kairo adopts exclusivity and it applies **only inside a threaded extent**. Single-threaded code retains arbitrary mutable aliasing. A shared allocation in an extent is either all-readers (every capture `*const T`, no check, free shared reads) or exactly one writer and no other accessor. A reader and a writer to the same allocation with no synchronization is a read/write race a hard error. The asymmetry with single-threaded aliasing is deliberate: a data race is UB that no runtime check can rule out, so the rule tightens precisely at the boundary where optimism becomes unsound.

3. **No Tier-R fallback for shared mutable state.** Bounds, epoch/UAF, and nullability must be proven statically for any shared mutable allocation, or the access hard-errors. On a read-only shared allocation, normal Tier-R checks apply (rule 2 makes the metadata stable).

4. **Captured-stack escape from a task Tier N always.** A pointer to the spawning frame's stack, captured into a task that can outlive the frame (detached, or awaited after the frame returns), is a hard error. Heap-lifting the value does not fix a cross-thread lifetime, so this is never promotable. The fix is capture-by-transfer (the task owns its copy) or an explicit heap allocation moved into the task.

5. **What may cross the boundary.** A value captured by transfer has its ownership *fully* transferred the parent cannot touch it after the spawn. A value captured by address makes its allocation shared, subject to rules 1-3. A pointer into a [**scoped allocator**](../allocators.md#scoped-allocator) cannot be captured into a task that outlives the allocator scope (Tier N the arena frees it, and the free also races the task). A [`NON_TRANSFER`](../ownership.md#non_transfer-types) type cannot be transfer-captured into a task at all (nothing to transfer); it may only be shared read-only by address.

6. **`await` re-establishes facts.** `await` is a happens-before edge. After it, the joined task's writes are visible and ordered, its captured pointers are released, and the allocations it touched return to single-threaded analysis. An allocation that was demoted to "shared, read-only" inside the extent may be a normal mutable `*T` again after the `await` that joins its only other accessor. Strict mode is scoped to the extent, not sticky for the rest of the program.

7. **Detached tasks (never awaited).** With no join there is no happens-before edge, so the task's captured allocations are shared for the rest of the program (or until the task provably ends, which Tether usually cannot prove). Any allocation a detached task captures by pointer and that anyone writes after the spawn is a hard error. The clean pattern detached tasks capture by value only, owning everything they touch is recommended explicitly.

One allocation's states across a task's extent, from the rules above:

```mermaid
stateDiagram-v2
    state "single-threaded" as Single
    state "shared read-only" as RO
    state "shared mutable" as RW
    state "shared for the rest of the program" as Detached
    state "owned by the task" as Owned
    [*] --> Single
    Single --> RO : spawn, captured only by const pointer
    Single --> RW : spawn, captured by a mutating pointer
    Single --> Owned : spawn, captured by transfer
    RO --> Single : await, a happens-before edge
    RW --> Single : await, a happens-before edge
    RO --> Detached : never awaited
    RW --> Detached : never awaited
```

## Sharing syntax

For [**closures and lambdas**](../../expressions/closures.md#capture-modes), read-only sharing across a thread boundary is expressed by capturing with `const *` and nothing else. A `const *` capture is a `*const T` into the captured allocation; it cannot mutate the target, which is exactly what rule 2 requires for free shared reads. A plain `*` (mutating) capture into a task makes the allocation a shared *mutable* allocation and triggers the single-writer analysis.

For **functions marked `async`**, the read-only guarantee is carried in the parameter type. The pointer parameter is pointer-to-const, so the threaded body cannot mutate the caller's value through it:

```kairo
fn foo(a: *const i32) async -> i32 {
    // reads through `a`; *a = ... would not compile
    return *a + 1
}

var fut = spawn foo(&x)     // begins executing immediately
var res = await fut         // join point, happens-before edge; x is read-only over the extent
```

Here `x`'s allocation is shared read-only for the extent of `fut` (because `foo`'s parameter is `*const i32`), so the parent reading `x` during the extent is sound. Had `foo` taken `a: *i32` and written through it, `x` would be a shared *mutable* allocation and the parent touching `x` before the `await` would be a hard error under rule 2.

The borrow is live from the `spawn` to the matching `await`. Parent access to a shared-*written* allocation inside that window is a hard error this is the core threading rule, and the single-writer and reader/writer rules are its consequences.

## See also

- [Tether](README.md)
- [Proof Model](proof-model.md)
- [Bounds and Provenance](bounds.md)
- [Ownership and Promotion](promotion.md)
- [Tether Internals](internals.md)
- [Concurrency](../concurrency.md)
- [Closures](../../expressions/closures.md)
- [Ownership](../ownership.md)
