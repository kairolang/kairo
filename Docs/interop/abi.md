# ABI Contract & Verification

## Link-time ABI Verification

Flag translation only sees a single invocation. Objects compiled at different times, by different people, with different flags, and linked later are outside its reach. **[`kld`](https://www.kairolang.org/docs/toolchain/kld/)** checks two things across them, and each object produced by `kairo` or `kcc` carries a small ABI note section for it:

- the calling conventions the object defines or calls (`@preserve_most`, `@preserve_all`, `@preserve_none`), and the LLVM major that generated it. LLVM does not keep these conventions stable across releases, so `kld` rejects a link in which two objects that use them were built by different LLVM majors (see [Calling conventions](../expressions/functions/declarations.md#calling-conventions)). An object that uses none of them has no such record and never takes part in this check. Objects compiled to bitcode for link-time optimisation (`-flto`, `kcc -c -emit-llvm`) carry the note and are checked like native objects.
- whether the object sets the [global allocator](../memory/allocators.md#global-allocator), or was compiled without `__KAIRO_GLOBAL_ALLOCATOR_SET__` so that its allocations go to the system allocator. The spelling without the trailing underscores, `__KAIRO_GLOBAL_ALLOCATOR_SET`, is still accepted through 0.3.x and is removed in 0.4.0. `kld` rejects a link in which one object sets the global allocator and another was compiled without the macro, since the second would allocate around the program's allocator.

A mismatch is a link error naming the objects:

```
error: '@preserve_most' is used by a.o (LLVM 22) and b.o (LLVM 23); this calling convention is not stable across LLVM versions; rebuild both
```

```
error: b.o sets the global allocator, but a.o was compiled without __KAIRO_GLOBAL_ALLOCATOR_SET__, so its allocations go to System and bypass it; rebuild a.o with --global-allocator-set
```

### Objects not built with the Kairo toolchain

`kld` links ordinary C++ objects, including prebuilt system libraries. Those have no ABI note and take no part in either check; `kld` does not warn about them. Settings that change type layout, such as `-fno-rtti` against `-frtti`, are not recorded and not compared, so objects built with mismatched settings link and can fail at run time.

## Name mangling

Kairo does not implement Itanium or MSVC mangling itself. Kairo constructs the corresponding Clang declaration and asks Clang's `MangleContext` for the symbol. Both ABIs come from the same source of truth as the C++ side of the boundary, and there is no second implementation to drift.

---

## ABI Compatibility

Kairo emits object code conforming to the platform's native C++ ABI:

- **Unix-like systems:** Itanium C++ ABI
- **Windows:** Microsoft C++ ABI

Name mangling, vtable layout, RTTI, and struct layout all follow the platform convention, so Kairo `.o`/`.obj` files link with object files from any ABI-compliant C++ compiler without shims or translation layers.

[`ffi "c++"` declarations](../modules/imports.md#ffi-linkage-declarations) use C++ mangling. `ffi "c"` declarations use C mangling (no decoration). This matches the behavior of `extern "C++"` and `extern "C"` in C++.

Two Kairo-specific guarantees strengthen the baseline:

- **Kairo never throws.** See [above](exceptions.md#kairo-to-c-kairo-never-throws).
- **Calling conventions and the global allocator are recorded in the object and verified at link.** See [Link-time ABI verification](#link-time-abi-verification).

### ABI stability across compiler stages

Tether adds information to what the compiler emits and changes none of it, so the ABI does not change:

| Compiler | Emits |
|---|---|
| Without Tether (the current, self-hosted compiler) | Object code with mangled symbols, and `--emit-headers` headers. |
| With Tether (targeted for 0.5.0) | The same, plus lifetime, aliasing, and ownership attributes derived from Tether analysis. |

Objects from either compiler are ABI-compatible. Tether's additions give the C++ side more static checking, not a different layout.

---

## Declaration Ordering

C++ requires a type to be complete before it is used by value. Kairo does not impose that ordering on the programmer (declarations may appear in any order in a `.k` file), so an `--emit-headers` header orders its declarations validly, in three phases:

1. Forward declarations for every user type, in any order. This satisfies every pointer and reference edge.
2. Function and method declarations, in any order.
3. Type definitions, in dependency order over **by-value** edges only: value members, bases, enum payload fields, fixed-array elements, the value of a nullable, and template arguments that land by value.

A cycle in the phase-3 graph is a genuine error: a type whose definition requires its own layout has no finite size. It is diagnosed on the Kairo side with the full cycle path:

```
error: recursive type definition requires infinite size
  `A` contains `B` by value
  `B` contains `A` by value
  note: use `*A` to break the cycle
```

Pointer and reference members do not create this edge, which is why `struct B { *A a; }` is legal alongside `struct A { B b; }`.

Modules that import each other get headers that include each other. Each such header defines the records of the cycle its own definitions hold by value, each under a guard of its own, so a C++ file may include them in any order.

---

## See also

- [C & C++ Interoperability](README.md)
- [kairo, kcc & Cross-compilation](toolchain.md)
- [Calling C and C++ from Kairo](calling.md)
- [Using Kairo in C++](exposing.md)
- [Allocators & Ownership](memory.md)
- [Exceptions & Panics](exceptions.md)
- [Attributes](../compile-time/attributes/README.md)
- [Built-in Attributes](../compile-time/attributes/builtin.md)
- [Classes](../types/classes/README.md)
