# Codegen

Code generation takes the lowered tree of a translation unit (TU) and hands it to the backend. Its input is the core that lowering leaves ([Lowering.md](Lowering.md#the-core)). Calls through interface bounds are specified in [Witnesses.md](Witnesses.md), and the instantiation model behind generics in [Generics.md](Generics.md#instantiation-model). What a C++ caller or includer sees of a Kairo declaration is specified in [Interop.md](Interop.md).

## Model

Kairo has its own front end and its own semantic analysis. It lexes, parses, resolves names, types expressions, selects overloads, checks ownership, effects and interface conformance, checks generic bodies against their bounds, decides which instances exist, and lowers each program to a small core ([Lowering.md](Lowering.md#the-core)). Clang and LLVM are the backend. Kairo hands clang that core as a stream of C++ tokens; clang instantiates templates, evaluates compile-time code, lays out types, applies the target's calling convention and generates machine code.

Kairo's analysis is not yet independent of the backend's. The backend also decides in six categories:

- Unchecked generic bodies. Some generic bodies in the builtin and standard libraries are not checked against bounds ([Generics.md](Generics.md#body-regimes)). The backend resolves and checks every call in such a body, per instance.
- The C and C++ boundary. What an imported C or C++ declaration is comes from clang: which file a header import names, what the header declares, the members of an instance of an imported template, and the layout of an imported type ([Interop.md](Interop.md)). For a call into an imported C++ declaration the backend completes what Kairo does not read: it deduces the remaining arguments of an imported template, finds an imported free operator, supplies trailing default arguments, and converts an argument to a parameter type that Kairo cannot read. It matches a C++ exception arm of a `try` by the C++ rules for a handler.
- Compile-time evaluation. The backend evaluates `eval` functions, `eval` bindings and computed values such as array extents, and chooses the branch of an `eval if` that Sema did not fold.
- Per-instance choices in generic code. The backend selects the specialization that serves an instance, lays the instance out, and settles what Sema left undecided for it, such as the formatter of an f-string hole whose type only the instance knows. Where Sema predicts the outcome, the prediction is checked when the instance is compiled.
- Instances that Kairo does not enumerate. The backend instantiates a member generic of a generic class, an instance over a computed value, and what Kairo never names, such as a coroutine's promise or a C++ library algorithm that calls a Kairo comparator.
- Run-time mechanisms and implicit operations. The backend initializes and destroys globals, destroys a local at scope exit when nothing ends the local early, implements a generator as a coroutine, performs the run-time check of a downcast, chooses between the copy and the move constructor of a record argument, and applies an implicit conversion through a member's `op as`.

An agreement check compares the backend's binding of each call with Kairo's, for the calls that Kairo binds ([SemaAgreement.md](SemaAgreement.md)).

Each TU's stream holds the declarations the TU needs, its own and those it imports, then the bodies it defines together with the generic and `inline` bodies of other TUs that it can see, then the definitions of the generic instances it is the home of.

Three rules govern code generation for the calls and names that Sema binds. The categories above are their exceptions.

1. Code generation renders the decisions Sema made. A name is spelled from its declaration, a type from its canonical type, and a call from the callee Sema chose. Code generation performs no lookup of its own.
2. The stream is written so that what Sema chose is the backend's one candidate, and the agreement check tests that it was. A Kairo name is written fully qualified, an argument that is not a record is cast to its parameter's type where the two differ, a compound expression is parenthesized, an operator that Kairo declares is an explicit call, and a generic instance that another TU is the home of is declared as defined elsewhere.
3. Lowering reduces; code generation takes the core. A node of a kind that a lowering removes is an internal compiler error in code generation, which names its owner. Two leftovers escape that: a null test that its lowering missed is reported under another lowering's name, and a narrowed read of a nullable that its lowering missed is not caught.

The code-generating words of the command line reach Kairo's own TUs as they reach a C or C++ input: `-fPIE`, `-fpic`, `-fsanitize*`, `-fopenmp*`, `-fno-builtin*` and `-mmcu`. `-ffreestanding` means `-fno-builtin`. They are part of the key of the stored objects. When the link has no C library and no os layer, the code generated for a Kairo TU forms no library call of its own, so a loop or a copy is not turned into a call to a function that the link does not hold.

## Diagnostics

Code generation reports these codes. The codes are defined in [Diagnostics.md](Diagnostics.md#codes).

| Code | Meaning |
|---|---|
| I011W | a declaration or an expression reached code generation with no type |
| SC241W | under `-Wshift-count-unproven`: a masked shift on ARM32, in the user's own code |
| I012W | the Sema agreement check: the backend bound a call to a declaration other than the one Sema chose ([SemaAgreement.md](SemaAgreement.md)) |
| SC333E | two member specializations overlap for one instance and argument list ([Generics.md](Generics.md#member-specializations)) |
| U001E | the name of a primitive type is used as the name of a declaration |
| I003E | internal compiler error, raised at a source location |

Any other failure of code generation is an internal compiler error. One raised with no source location stops the compiler without a diagnostic code.

## `@assume`

`@assume(c)` tells the optimizer that `c` holds. What it does depends on the optimization level:

- At `-O1` and above, `c` is not evaluated.
- At `-O0`, `c` is evaluated, and a false one traps at the statement.

From `-O1`, an `@assume(c)`, a direct call of `__builtin_assume` or a call of `__builtin_unreachable` outside `unsafe` is SC362W: the test that `-O0` makes is gone, so a false condition is undefined behavior, and the warning asks for `unsafe` to acknowledge that. At `-O0`, and inside `unsafe`, there is no warning. The statement form `unsafe { @assume(c) }` is the acknowledged spelling.

## `__builtin_unpredictable`

`__builtin_unpredictable(cond: bool) -> bool` returns `cond` and tells the optimizer that a branch on it is unpredictable, which lets the optimizer turn the branch into a select. The hint holds only where the call is the whole condition of an `if`, parentheses aside. Anywhere else the call still returns `cond`, and the hint is lost. `@unpredictable if c { }` marks the condition the same way. The attribute applies only to an `if` statement, as `@likely` and `@unlikely` do.

## Speculative devirtualization

Kairo runs its own LLVM module pass, `spec-devirt`, over each Kairo TU at the start of the optimization pipeline, before the inliner. It runs above `-O0` and not under `-Os` or `-Oz`. kcc's C and C++ compiles do not run it.

A virtual call collects its possible targets from every vtable in the module with the same type. Pure and deleted virtuals are not targets. A call with more than one target, up to a fixed limit, where each target is defined in the module, has the call's signature and is under a size limit, is versioned, the most derived class first and the base's own body last. A call site in a function optimized for size, a `musttail` call and a call with a pointer-authentication bundle are left alone.

A versioned call compares the object's vtable pointer with each vtable's address when the vtables are few and the pointer is available as a value, and compares the loaded slot with each target otherwise.

The original indirect call stays as the fallback, so the rewrite needs no closed hierarchy: a C++ subclass, a class the TU does not see, or a vtable from a shared library takes the indirect call. A call whose targets' vtables are in another module's TU stays indirect.

A call site with one possible target is left to LLVM's own speculative pass, which Kairo TUs enable above `-O0` (`-fdevirtualize-speculatively`). `--disable-kairo-pass=spec-devirt` turns off both, so neither kind of site is versioned.

## Safe pointers never null

With `-fnonnull-safe-pointers`, a safe `*T` parameter, a returned `*T` and a `*T` read from a field are handed to the backend as never null, so a null test on one folds away above `-O0`; at `-O0` a null reaching one of these traps there. `*T?`, `unsafe *T` and types that depend on a generic parameter are unchanged. The flag is off by default.

## Kairo passes

Kairo runs LLVM passes of its own at fixed points of LLVM's pipeline. `--print-kairo-passes` lists them, and `--disable-kairo-pass=<name>` removes one.

`alloc-model` runs at the start of the pipeline, above `-O0`. It tells LLVM which functions allocate and free, in two families:

- the runtime heap's allocation and free functions;
- `kairo_global_alloc`, `kairo_global_alloc_zeroed` and `kairo_global_free`, the symbols that a program provides when it sets its allocator with `@set_global_allocator(A)`. In the file that defines them they are `A`'s code, which LLVM reads and inlines as any function.

Both families are annotated only where the functions are declarations. Reallocations and in-place resizes are not marked: the frees are sized, and folding a free of a reallocated block into a free of the original would send a block to the wrong free. Scoped, arena and user allocators reached through an allocator scope are left alone.

The language rule this implements: above `-O0`, an allocation whose block nothing observes may be removed together with its free. A removed allocation cannot fail, so its null test folds to "not null", and a global allocator that counts or logs its calls sees fewer of them than at `-O0`.

`alloc-split` runs at the peephole point, above `-O0` and not under `-Os` or `-Oz`. It skips generator bodies and functions optimized for size. It makes those facts reach a plain `@create` and `@destroy` and the rest of the family that uses the current allocator. Each of them takes the global heap when no allocator scope is open, so an allocation and its free in one function are two tests of the scope stack. The pass copies the path on which no scope is open, and on that copy the allocation and its free are one annotated pair, which LLVM can remove. The path with a scope open is unchanged.

`guard-hoist` runs at the peephole point, above `-O0` and at every size level. Where both successors of a conditional branch hold nothing but a guard, a test of one condition whose failing side ends the program the same way in both (the same instructions on the same operands, ending in `unreachable`), the guard is tested once, before the branch. A bounds-checked access written in both arms of an `if`, such as `arr[k] = a` in one and `arr[k] = b` in the other, then has one check, and LLVM can merge the arms and turn the branch into a select. Both arms fail the same way under the same condition, so a failing access reports the same index and length. The failure kept for both arms has the two arms' merged debug location.

The pass relies on allocator entry points returning with the scope stack as they found it. That holds for the program's global allocator as a requirement: the `kairo_global_*` functions of a `@set_global_allocator` allocator must leave the stack as they found it. A call of unknown effect between the two tests ends the copy, because a callee may return with a scope open.

The size of a split is limited, per split and per function. A copied path holds an annotated allocation and no loop, and a test inside a loop is split within one iteration. The pass does not reach an allocation whose size is not a compile-time constant, an allocation and a free in different functions (the containers), or any pair with an unknown call between the two.

`vec-stack` runs at the vectorizer start point, after inlining and before `strip-mine`, above `-O0` and not under `-Os` or `-Oz`. It skips functions optimized for size, naked functions, generator bodies before their split, sanitized functions and functions with funclet exception handling. A module that defines an allocator's free entry point or the vector's heap entry points is left unchanged. For a local vector whose buffer is only read, written, compared, copied, grown and freed in the function, and passed only to callees that neither keep nor free it, the pass reserves a block in the frame, at most 256 frame bytes a function. The vector's first allocation takes that block when the requested size fits, the block is unused and no allocator scope is open. Growth past the block copies the elements to a heap block of the capacity the heap path would have chosen. Freeing the frame block releases it. Every other path is unchanged, so the size and capacity a program observes, the order of destruction and panics are the same with the pass on or off. A program sees fewer calls to its global allocator.

`strip-mine` runs at the vectorizer start, from `-O2` and not when optimising for size or with loop unrolling off. A counted loop with one exit, a constant start and step 1, whose index `i % N` or `i & (N - 1)` (N from 2 to 16) selects an element of a small local array, is unrolled by N with a remainder loop for the last `n % N` iterations. In each unrolled copy the remainder is the constant lane. A signed remainder requires an index that is never negative.

Under link-time optimization the passes run in the compile of each file, at the fixed points above (the vectorizer-start passes at the end of the thin pre-link); the linker's own pipeline runs none of them.
