# Allocators & Ownership

## Allocators and Ownership

Heap ownership crosses the boundary in both directions, using the mechanism C++ already has for exactly this purpose.

### Class-specific `operator new` and `operator delete`

In C++-facing output (an `--emit-headers` `.hh`, or the interface `kcc` produces for `#include "x.k"`), every Kairo class, struct and ADT enum carries class-scope allocation functions bound to Kairo's [global allocator](../memory/allocators.md#global-allocator). The compiler defines them; Kairo code cannot define or overload them. A Kairo type defines only its constructors and its destructor ([`op finally`](../abstraction/operator-overloading.md#finally-operator), which is the C++ destructor, not an allocation function). The module's own object has none: Kairo code frees with `@destroy`, which calls the allocator itself.

```cpp
class MyKairoClass {
public:
    static void *operator new(size_t);
    static void  operator delete(void *, size_t);
    static void *operator new[](size_t);
    static void  operator delete[](void *, size_t);
    ~MyKairoClass();
    // plus the aligned (std::align_val_t), std::nothrow_t and placement forms
};
```

So from C++, the ordinary spelling is the correct one, and it goes through Kairo's allocator, not C++'s:

```cpp
MyKairoClass *p = new MyKairoClass("hi");
delete p;   // runs Kairo's destructor, then returns memory to Kairo's global allocator
```

This works because Kairo defines the class, and therefore the [destructor](../types/classes/lifecycle.md#destructors---op-finally). `~MyKairoClass` performs Kairo's destruction semantics; C++'s `delete` sequences destructor-then-deallocate, which is the same pair of operations Kairo spells as [`@destroy p`](../types/classes/lifecycle.md#freeing-memory). A block `@create` made may be freed by a C++ `delete`, and a block C++ `new` made may be freed by `@destroy`.

The throwing `operator new` forms never return null and never throw: when memory runs out the program stops with `kairo: out of memory` (exit 134), as Kairo's own default out-of-memory hook does. The `std::nothrow_t` forms return null.

Pointer parameters and return values stay raw `*T`. There is no wrapper type, no ABI change, and no cost at the call boundary.

### Global `operator new` overrides do not affect Kairo objects

A class-specific `operator new` takes precedence over a global replacement. A C++ translation unit that overrides global `new`/`delete` (for a pool, an instrumented heap, a leak tracker) therefore does not touch Kairo allocations. The isolation is structural, not a restriction.

### The operators bind to the *global* allocator, always

Kairo's [scoped allocator](../memory/allocators.md#scoped-allocator) mechanism works by swapping the allocator the process is currently using. The class-specific `operator new` and `operator delete` deliberately **bypass** that indirection and address the global allocator directly.

This matters when C++ runs `delete p` on a globally-allocated Kairo object while a Kairo scoped allocator is active. If `operator delete` followed the ambient allocator, that object would be handed to the arena's deallocator instead of the global one. Binding to the global allocator unconditionally makes the pairing correct regardless of what is active at the call site.

The invariant that makes this sound: **objects reachable from C++ were allocated by the global allocator.** A pointer allocated through a scoped allocator that escapes the allocator's scope is a hard error under [Tether](../memory/tether/README.md), so a scoped-allocated object cannot reach a C++ `delete` in the first place.

### Memory that belongs to C++: `@cxx::new` and `@cxx::delete`

`@create` and `@destroy` use Kairo's allocator. Memory that crosses into or comes from C++ code and must follow C++'s own allocation (a type a C++ library allocates and frees itself, a pointer a C++ API takes ownership of) uses the `@cxx::` forms, which are C++'s own `new` and `delete` of the type:

| Kairo | C++ equivalent | Result |
|---|---|---|
| `@cxx::new T(args)` | `new T(args)` | `unsafe *T` |
| `@cxx::new [T; n]` | `new T[n]` | `unsafe *T` |
| `@cxx::delete p` | `delete p` | |
| `@cxx::delete [] p` | `delete[] p` | |

```kairo
var p = @cxx::new Widget(4)   // C++ new (Widget is a class from a C++ header): unsafe *Widget
hand_to_cxx_owner(p)
@cxx::delete p                // C++ delete, for memory C++ gave back
```

Pair them: `@cxx::new` memory is freed with `@cxx::delete`, never `@destroy`, and `@create` memory with `@destroy`, never `@cxx::delete`. The `@cxx::` forms are for memory that crosses to C++. For a C++ type they use C++'s heap. For a Kairo class, struct or enum with payloads they use the global allocator, as C++'s `new` and `delete` of that type do, so `@cxx::new` pairs with a C++ `delete` and a C++ `new` with `@cxx::delete`. Storage that stays in Kairo is `@create` / `@destroy`. A type declared in a function, nested in a generic type, or nested as `priv` or `prot` stays on C++'s heap and must be freed by `@cxx::delete`.

### What is still an error

Kairo's own pairing rules and the allocation operators above make `new` / `delete` across the boundary valid. They do not make every deallocation valid:

- `free()` on a pointer from [`@create`](../memory/pointers.md#heap-allocation): wrong deallocator, no destructor.
- `@destroy` or `@cxx::delete` on a pointer from `@alloc`: `@alloc` returns untyped storage with no constructed object.
- `delete` on an object allocated by a C++ `operator new` override in a TU that predates the Kairo declaration.

These are what the [ownership annotations](#ownership-annotations-in-generated-headers) below are for.

### `CxxNewAllocator`

For code that wants Kairo's *own* allocations to follow C++'s allocation path, so that a global `operator new` override does apply to them, `core` is to provide `CxxNewAllocator`. Not yet: it does not exist. `core::CxxNewAllocator` is an unknown name today (R021E); only a stub sits in a draft file of the standard library.

```kairo
@set_global_allocator(core::CxxNewAllocator)
```

This will be the unusual case, not the default. A global allocator that does exist is a class with the static allocator functions of `builtin::base::alloc` (`alloc`, `free`, `resize`, `realloc`, `alloc_zeroed`). `@set_global_allocator` with such a class works and routes `@create` and `@destroy` through it. Like any [global allocator](../memory/allocators.md#global-allocator) it is chosen once per program: one file sets it, and every file and library linked in follows.

### Ownership annotations in generated headers

> [!NOTE]
> The headers of 0.3.3 carry none of the attributes in this section. No emitted declaration has `ownership_returns`, `ownership_takes`, `[[clang::lifetimebound]]` or the `[[gsl::Owner]]` / `[[gsl::Pointer]]` pair, and no header declares `kairo_alloc` or `kairo_free`.

The specified shape, which arrives with Tether, tags declarations emitted for the C++ side with Clang's ownership attributes, keyed to the Kairo allocator identity:

```cpp
void *kairo_alloc(size_t) __attribute__((ownership_returns(kairo_global)));
void  kairo_free(void *)  __attribute__((ownership_takes(kairo_global, 1)));
```

Clang's static analyzer (`MallocChecker`) would use these to flag mismatched allocation and deallocation across the boundary. Because `kcc` controls the compiler invocation, the check would be a driver flag rather than a separate `scan-build` step.

> [!NOTE]
> The allocator identity string is part of the interop contract and is pinned in the ABI specification. Both sides must agree on it.

Kairo's own semantic analysis enforces the same rule independently and produces a Kairo-quality diagnostic. The attributes would let C++ consumers benefit too.

### Lifetime annotations

Where the Kairo side can prove the relationship, emitted declarations would carry `[[clang::lifetimebound]]` and the `[[gsl::Owner]]` / `[[gsl::Pointer]]` pair. These are diagnosed during ordinary compilation via `-Wdangling`, so a lifetime relationship proven on the Kairo side becomes a compile-time warning on the C++ side.

## See also

- [C & C++ Interoperability](README.md)
- [kairo, kcc & Cross-compilation](toolchain.md)
- [Calling C and C++ from Kairo](calling.md)
- [Using Kairo in C++](exposing.md)
- [Exceptions & Panics](exceptions.md)
- [ABI Contract & Verification](abi.md)
- [Tether](../memory/tether/README.md)
- [Ownership](../memory/ownership.md)
