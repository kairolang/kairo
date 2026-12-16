# Allocators

Allocation goes through [`@create T()`](pointers.md#heap-allocation) and `@destroy`; both route to the allocator in effect at that point. `@destroy p` runs the destructor (`fn op finally`) of `*p` and returns the memory to the allocator (`@free p`). Kairo has no `delete` expression, and `x.finally()` runs the destructor early without freeing. See [Freeing memory](../types/classes/lifecycle.md#freeing-memory). Three kinds exist, chosen by scope: **global**, **scoped** and **freestanding**.

### Global allocator

The default for [`@create T()`](pointers.md#heap-allocation) and all standard-library heap operations. Out of the box it is `System`, the runtime's bundled [mimalloc](https://github.com/microsoft/mimalloc) (see [Sharing the heap with C and C++](#sharing-the-heap-with-c-and-c)). A program replaces it with `@set_global_allocator`, on a line of its own at file scope:

```kairo
class Arena {
    static fn alloc(size: usize, align: usize) -> unsafe *u8 { ... }
    static fn free(ptr: unsafe *u8, size: usize, align: usize) { ... }
    static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool { ... }
    static fn realloc(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8 { ... }
    static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { ... }
}

@set_global_allocator(Arena)
```

The choice is made when the program **links**, not per file: every file's allocations, and those of every library linked in, go to `Arena` without any of them mentioning it. The argument must be a class or struct with the five static functions above (the `FullAllocator` interface); a missing one is an error at the attribute.

**One per program.** Exactly one linked file may set it. A second in the same file, or in another file of the same build, is a compile error naming both; two objects compiled separately that each set it are a link error naming both objects. A library should not set the global allocator: that decision belongs to the program. Libraries that want their own memory use a [scoped allocator](#scoped-allocator) or the `_in` functions with an allocator of their own.

How it works, and what is fixed for compatibility, is under [The global allocator ABI](#the-global-allocator-abi).

### Scoped allocator

An allocator with RAII semantics it frees everything it allocated when it leaves scope.

`@create`, `alloc_raw` / `free_raw` and `string` follow the open scope. The vector, the hash map and the hash set do too:

- A container built inside an open scope takes its block from the innermost scope, and grows and frees through it.
- A container whose block came from elsewhere keeps that allocator when it grows inside another scope: growth, a rehash and replacing a block go to the owner of the old block.
- An empty container has no block, so its first block comes from the scope in effect when it is first allocated.
- Zeroed allocation in a scope is the scope's allocation plus a clear.
- A value that owns memory and outlives the scope cannot be changed inside it: a non-`const` method call, an element store, a compound assignment, an `@inout` argument, or a pointer to it passed to a parameter that points at a non-`const` value, is error [SC368E](../errors/diagnostics.md#sc368e-a-value-that-owns-memory-leaves-its-allocator-scope-or-arena), because an empty container would take its first block from the scope. That covers a local declared before the scope, a static, a parameter, and what a pointer parameter points at. Grow it before the scope opens or after it closes, or move it into a local of the scope (`var w = v`) and grow that.

Coroutine frames and direct C `malloc` calls are not scope-aware.

A pointer allocated through a scoped allocator that escapes the allocator's scope is [**Tier N**](tether/proof-model.md#the-residual-table). The arena frees the memory at scope end; no smart pointer and no runtime check rescues a pointer to freed arena memory (and across threads, the free races the access). The escape increments the allocation's epoch at the scope close, so the escaping pointer fails C1 by the same machinery as any other dangling pointer. The only fix is restructuring: allocate through the global allocator, or move the scoped boundary outward.

### Arena allocators

`@set_scoped_allocator(A)` on a [function or block](../compile-time/attributes/builtin.md#set_scoped_allocator) opens a scope of `A` for its body. On a class or struct, each object owns an arena of `A`, freed when the object is destroyed, and every method of the type allocates from it. For that, `A` implements `ArenaAllocator`: the five static allocator functions plus static `arena_open`, `arena_close`, `arena_enter`, `arena_leave` and `arena_range`.

| Function | Job |
|---|---|
| `arena_open() -> usize` | Makes a new, empty arena and returns its handle, never 0 |
| `arena_close(arena)` | Frees every block of the arena, and the arena |
| `arena_enter(arena) -> usize` | Makes `arena` the one `alloc` serves; returns the handle it replaces (0 when none) |
| `arena_leave(previous)` | Makes `previous` current again |
| `arena_range(arena) -> (unsafe *u8, unsafe *u8)` | The half-open address range `[lo, hi)` of the arena's blocks, fixed for its life |

```kairo
@set_scoped_allocator(Arenas)
class Log {
    pub var text: string
    fn add(self, s: string) { self.text.push_str(s) }   // allocates from this Log's arena
}
```

The object carries two hidden fields (16 bytes) and is move-only unless it writes a `@copy` constructor. A derived class does not inherit the arena. Nested scopes of one allocator type work: a function that calls itself under `@set_scoped_allocator(A)` opens one scope per call, and a single range serves them all.

**The escape.** A value that owns arena memory and leaves its object (a copy of a string or vector field returned, a field moved out) is error [SC368E](../errors/diagnostics.md#sc368e-a-value-that-owns-memory-leaves-its-allocator-scope-or-arena). A field changed from outside the class's methods is SC368E too, unless the scope in effect uses the class's allocator and the object lives inside that scope. Keep such values inside the object, or `.copy()` them into the caller's memory. Growing a field of `self` inside a scope opened in one of the class's methods is SC368E as well: the scope, not the object's arena, serves the growth, whatever allocator it names, and frees the block when it closes while the object keeps it.

### Freestanding allocator

A scoped-allocator variant for embedded and bare-metal targets, conforming through `static` functions only no indirection, no vtable. The compiler replaces `@create T()` with a direct static call plus placement construction. Tether treats freestanding allocators identically to scoped allocators for lifetime tracking; the difference is a codegen concern.

`StaticHeap` is the allocator the library supplies for a program with no operating system. Blocks are freed in any order, a freed block joins its free neighbours, and `resize` grows a block in place when the block after it is free.

```kairo
@set_global_allocator(StaticHeap)
```

The heap starts with a static buffer of `-DKAIRO_STATIC_HEAP=<bytes>` bytes (64 KiB by default; under eight words, no static pool). `StaticHeap::add_region(ptr, len)` gives it more memory. `StaticHeap::set_grow(hook)` installs a function of type `unsafe fn(usize) -> (unsafe *u8, usize)` that the heap calls with the bytes it needs when a request fits nowhere; it returns a region or `(&null, 0)`. When the hook has nothing, the allocation returns `&null` and `create` runs the out-of-memory handler. `StaticHeap` is single-threaded.

---

## The Allocator Interface

A type passed to `@set_global_allocator`, or used as a freestanding allocator, must satisfy `Allocator` (and `@set_global_allocator` needs the whole `FullAllocator`: `Resizer`, `Reallocator` and `ZeroAllocator` too). Conformance is [structural](../abstraction/interfaces/README.md#structural-conformance) and goes through static functions only, so an allocator carries no instance state and no vtable:

```kairo
interface Allocator {
    static fn alloc(size: usize, align: usize) -> unsafe *u8
    static fn free(ptr: unsafe *u8, size: usize, align: usize)
}

interface Reallocator derives Allocator {
    static fn realloc(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8
}
```

An allocator that does not conform to `Reallocator` is grown with `alloc`, a copy, and `free`.

This is not the same thing as the `Heap` example on the Interfaces page. That is a [virtual interface](../abstraction/interfaces/README.md#virtual-interfaces): instance-based, called through a pointer with dynamic dispatch. `Allocator` is static and resolved at compile time.

---

## The global allocator ABI

The global allocator is five C symbols. The builtin's `Global` calls them; which allocator answers is decided by the linker:

```c
unsigned char *kairo_global_alloc(size_t size, size_t align);
void           kairo_global_free(unsigned char *ptr, size_t size, size_t align);
bool           kairo_global_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_global_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_global_alloc_zeroed(size_t size, size_t align);
```

- The runtime defines all five **weakly**, as `System`: mimalloc's allocation, free, realloc and zeroed allocation up to an alignment of `2 * sizeof(void *)`, its aligned variants past it. `resize` grows a block in place within mimalloc's block, or within a large block's mapping, and keeps any shrink. It refuses (`false`) a shrink from above 128 words to 128 words or less, so `realloc` moves the block: mimalloc's small free cannot release a block from a large page. On Linux, a block of 128 KiB or more may be a mapping, and a shrink of one to below 128 KiB is refused too.
- The file that writes `@set_global_allocator(A)` defines all five **strongly**, each a forwarder to `A`'s static function of the same name. A strong definition beats a weak one, so the program gets `A`. Two strong definitions are the duplicate-symbol error described above.
- C or C++ code can supply the global allocator the same way: define the five symbols (with C linkage) in any object of the link.
- Without LTO, a call through `Global` is one direct call to the symbol. With LTO the forwarder, and `A`'s functions where they are inline, inline into the caller.

The contract is `Allocator`'s: `align` is a power of two and `size` is never 0 (the front end handles both before an allocator is reached); `free` gets the size and alignment the block was made with, or the new size of its last successful `resize`/`realloc`; failure is a null return, never an abort; a failed `resize` or `realloc` leaves the block as it was; every function is thread-safe. `resize` never moves the block (`false`: nothing changed); `realloc` may (null: nothing changed). Every function returns with the [scoped-allocator](#scoped-allocator) stack as it found it: one that opens a scope closes it before it returns. The optimiser relies on this: it treats a call to the global allocator as one that cannot open or close a scope, so the choice a `@create` made between the innermost scope and the global allocator still holds at the `@destroy` after it. The names, the argument order and these types are fixed across compiler versions, so objects built by different Kairo releases, and hand-written C, link together.

### `ScopeFrame`

A [scoped allocator](#scoped-allocator) in effect is one `ScopeFrame` on the stack of the function that opened it, kept in a per-thread stack of chunks of 16 frames each (a plain global on targets with no threads), so the frames of nested scopes are contiguous within a chunk. Allocation goes to the top frame; `free` goes to the frame whose range holds the address, or to the global allocator when none does. Code built by different compiler versions shares this stack, so the frame's layout is ABI: eight pointer-sized fields, in this order, with no padding between them (64 bytes on a 64-bit target):

| # | Field     | Type                                                          |
|---|-----------|---------------------------------------------------------------|
| 0 | `alloc`   | `unsigned char *(*)(size_t size, size_t align)`                |
| 1 | `free`    | `void (*)(unsigned char *ptr, size_t size, size_t align)`      |
| 2 | `resize`  | `bool (*)(unsigned char *ptr, size_t old, size_t new, size_t align)` |
| 3 | `realloc` | `unsigned char *(*)(unsigned char *ptr, size_t old, size_t new, size_t align)` |
| 4 | `lo`      | `unsigned char *`, the first address the allocator hands out   |
| 5 | `hi`      | `unsigned char *`, one past the last                           |
| 6 | `agg_lo`  | `unsigned char *`, the lowest `lo` of this frame and every frame below it |
| 7 | `agg_hi`  | `unsigned char *`, the highest `hi` of this frame and every frame below it |

The four functions are the allocator's static functions, with the same contract as the global symbols. `lo`/`hi` are the allocator's `range()` when the scope opened. Reordering, removing or retyping a field is an ABI break between objects built by different compiler versions.

---

### Sharing the heap with C and C++

On ELF targets (Linux and FreeBSD) and on WebAssembly, the bundled mimalloc also replaces `malloc` and `free` for the whole program, so C, C++ and Kairo share one heap and a block may cross between them: a block `System` allocated may be released by C's `free`, with one exception. On Linux a Kairo block of 128 KiB or more may be a mapping of its own, outside mimalloc, so that it can grow without a copy; C's `free` or `realloc` of such a block crashes. Release a large Kairo block with Kairo (`free_raw`, `@destroy`, or by dropping its owner). Kairo freeing a block C allocated, of any size, works everywhere. On Windows, Apple and NetBSD targets it does not (Windows and Apple keep the CRT heap and malloc zones; NetBSD keeps its libc's jemalloc): there a block Kairo allocates is freed by Kairo, and a block C or C++ allocates is freed by C or C++.

The `-heaplib=kairo|libc` flag of [kcc](https://www.kairolang.org/docs/toolchain/kcc/#-heaplib) (`--heaplib=` on `kairo`) chooses whether mimalloc serves `malloc` and `operator new`. With `libc`, a link that holds Kairo code leaves them to the C and C++ libraries while Kairo's allocations still come from mimalloc, so a block Kairo allocated must not be passed to C's `free`. With `kairo`, a C or C++ link without Kairo code gets the same shared heap.

## Allocators and C++

In the C++ an including file sees (a `kcc` `#include "x.k"`, an `--emit-headers` header), every Kairo class, struct and ADT enum carries class-specific `operator new` and `operator delete`, defined by the compiler (Kairo code cannot define or overload them), that always bind to the global allocator. C++ code can `new` and `delete` Kairo objects directly, a C++ `delete` may free what `@create` made (and `@destroy` what C++ `new`ed), and a C++ global `operator new` override does not affect them. In the other direction, memory that must come from or go to C++'s allocator is allocated with `@cxx::new T(args)` (plain C++ `new`, returning `unsafe *T`) and freed with `@cxx::delete p`, never with `@destroy`. To route Kairo's own allocations through C++'s allocation path instead, set `core::CxxNewAllocator` as the global allocator. See [Allocators & Ownership](../interop/memory.md) for the details.

## See also

- [Tether](tether/README.md)
- [Pointers](pointers.md)
- [Ownership](ownership.md)
- [Allocators & Ownership (C++)](../interop/memory.md)
- [Unsafe](unsafe.md)
- [Built-in Attributes](../compile-time/attributes/builtin.md#the-allocation-attributes)

## Optimisation

Above `-O0`, an allocation made through the global heap directly (`@create(in: Global)`, `@alloc(in: Global)`) is optimised like `malloc` and `free`: an allocation that is never used is removed with its free, and stores into memory freed right after are dropped. An allocation that is removed cannot fail. Scoped, arena and user allocators are never treated this way; `--disable-kairo-pass=alloc-model` turns it off.
