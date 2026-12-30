# Codegen

Document identifier: KS-TLC-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: CGEN  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

Code generation takes the lowered tree of a translation unit and hands it to the backend. Its input is the core that lowering leaves, which KS-TLC-0007 1.0-w01 3.1 specifies.

These documents specify the related subjects:

a. Calls through interface bounds: KS-GEN-0004 1.0-w01 3.

b. The instantiation model behind generics: KS-GEN-0002 1.0-w01 3.1.

c. What a C++ caller or includer sees of a Kairo declaration: KS-FFI-0001 1.0-w01 3.3.

## 3 Requirements

### 3.1 Model

CGEN-1 Kairo has its own front end and its own semantic analysis, which do all of these:

a. They lex, parse, resolve names, type expressions and select overloads.

b. They check ownership, effects and interface conformance.

c. They check generic bodies against their bounds.

d. They decide which instances exist.

e. They lower each program to a small core.


CGEN-2 Clang and LLVM are the backend, which receives the core as a stream of C++ tokens. The backend does all of these:

a. It instantiates templates and evaluates compile-time code.

b. It lays out types and applies the calling convention of the target.

c. It generates machine code.


CGEN-3 The analysis of Kairo is not independent of the analysis of the backend. The backend also decides in these six categories:

a. Generic bodies that are not checked, as CGEN-4 states.

b. Calls and types from C and C++, as CGEN-5 and CGEN-6 state.

c. The evaluation of compile-time code, as CGEN-8 states.

d. The choices that each instance of generic code needs, as CGEN-9 states.

e. The instances that Kairo leaves out of its own list, as CGEN-11 states.

f. Operations at run time and implicit operations, as CGEN-12 states.


CGEN-4 Some generic bodies in the builtin and standard libraries are not checked against bounds. The backend resolves and checks every call in such a body, per instance.

KS-GEN-0002 1.0-w01 3.1.2 specifies the regimes of generic bodies.

CGEN-5 What an imported C or C++ declaration is comes from the backend. This covers these facts:

a. Which file a header import names, and what the header declares.

b. The members of an instance of an imported template.

c. The layout of an imported type.


KS-FFI-0001 1.0-w01 3.1 specifies header imports.

CGEN-6 For a call into an imported C++ declaration, the backend completes what Kairo does not read:

a. It deduces the remaining arguments of an imported template.

b. It finds an imported free operator.

c. It supplies trailing default arguments.

d. It converts an argument to a parameter type that Kairo cannot read.


CGEN-7 The backend matches a C++ exception arm of a `try` by the C++ rules for a handler.

CGEN-8 The backend evaluates `eval` functions, `eval` bindings and computed values such as array extents. It also chooses the branch of an `eval if` that Sema did not fold.

CGEN-9 The backend selects the specialization that serves an instance, and lays the instance out. It settles what Sema left undecided for the instance, such as the formatter of an f-string hole whose type only the instance knows.

CGEN-10 Where Sema predicts the outcome of a choice of CGEN-9, the prediction is checked when the instance is compiled.

CGEN-11 The backend instantiates these:

a. A member generic of a generic class.

b. An instance over a computed value.

c. What Kairo never names, such as the promise of a coroutine or a C++ algorithm that calls a Kairo comparator.


CGEN-12 The backend does these run-time and implicit operations:

a. It initializes and destroys globals.

b. It destroys a local at scope exit when nothing ends the local early.

c. It implements a generator as a coroutine.

d. It performs the run-time check of a downcast.

e. It chooses between the copy and the move constructor of a record argument.

f. It applies an implicit conversion through a member `op as`.


CGEN-13 For the calls that Kairo binds, an agreement check compares the binding of each call by the backend with that of Kairo.

KS-TLC-0012 1.0-w01 3 specifies the agreement check.

CGEN-14 The stream of each translation unit holds these, in order:

a. The declarations that the translation unit needs, its own and those that it imports.

b. The bodies that it defines, together with the generic and `inline` bodies of other translation units that it can see.

c. The definitions of the generic instances that it is the home of.


CGEN-15 CGEN-16, CGEN-17 and CGEN-18 govern code generation for the calls and names that Sema binds. The categories of CGEN-3 are their exceptions.

CGEN-16 Code generation renders the decisions that Sema made, and performs no lookup of its own. A name is spelled from its declaration, a type from its canonical type, and a call from the callee that Sema chose.

CGEN-17 The stream is written so that what Sema chose is the one candidate of the backend, and the agreement check tests that it was. The stream has these forms:

a. A Kairo name is written fully qualified.

b. An argument that is not a record is cast to the type of its parameter where the two differ.

c. A compound expression is parenthesized.

d. An operator that Kairo declares is an explicit call.

e. A generic instance that another translation unit is the home of is declared as defined elsewhere.


CGEN-18 Lowering reduces, and code generation takes the core. A node of a kind that a lowering removes is an internal compiler error in code generation, which names the owner of the node.

CGEN-19 A null test that a lowering missed is reported under the name of another lowering.

### 3.2 Code-generating words of the command line, and a link with no C library

CGEN-20 The code-generating words of the command line reach the translation units of Kairo as they reach a C or C++ input. The words are `-fPIE`, `-fpic`, `-fsanitize*`, `-fopenmp*`, `-fno-builtin*` and `-mmcu`.

CGEN-21 `-ffreestanding` means `-fno-builtin`.

CGEN-22 The words of CGEN-20 are part of the key of the stored objects.

CGEN-23 With no C library or os layer in the link, the code generated for a Kairo translation unit forms no library call of its own. A loop or a copy is then not turned into a call to a function that the link does not hold.

CGEN-90 The LLVM IR and the object that a `.k` file makes name `kairo` and its release as the compiler. A C or C++ file keeps the line of clang.

### 3.3 Size of a zero-sized type

CGEN-24 The size of a zero-sized type is the answer of Kairo, 0, and never the `sizeof` of the backend.

RATIONALE: C++ has no object of size 0. KS-TYP-0007 1.0-w01 3 specifies zero-sized types.

### 3.4 Diagnostics

CGEN-25 Code generation reports the codes that table 1 lists in 3.4.

KS-DIA-0001 1.0-w01 3.1 defines the codes, and KS-TLC-0012 1.0-w01 3 specifies the check behind `I012W`.

TABLE 1. Diagnostics

| Code | Meaning |
|---|---|
| `I011W` | a declaration or an expression reached code generation with no type |
| `SC241W` | a masked shift on ARM32 in the program itself, under `-Wshift-count-unproven` |
| `I012W` | the backend bound a call to another declaration than Sema chose |
| `I003E` | an internal compiler error, raised at a source location |

CGEN-26 Any other failure of code generation is an internal compiler error. One that is raised with no source location stops the compiler without a diagnostic code.

### 3.5 Attribute @assume

CGEN-27 `@assume(c)` tells the optimizer that `c` holds. Its effect depends on the optimization level:

a. At `-O1` and higher, `c` is not evaluated.

b. At `-O0`, `c` is evaluated, and a false one traps at the statement.


CGEN-28 From `-O1`, each of these outside `unsafe` is `SC362W`:

a. An `@assume(c)`.

b. A direct call of `__builtin_assume`.

c. A call of `__builtin_unreachable`.


RATIONALE: The test that `-O0` makes is gone, so a false condition is undefined behavior. The warning asks for `unsafe` to acknowledge that.

CGEN-29 At `-O0`, and inside `unsafe`, there is no warning for CGEN-28. The statement form `unsafe { @assume(c) }` is the acknowledged spelling.

### 3.6 Unpredictable branches

CGEN-30 `__builtin_unpredictable(cond: bool) -> bool` returns `cond` and tells the optimizer that a branch on it is unpredictable. The optimizer can then turn the branch into a select.

CGEN-31 The hint holds only where the call is the whole condition of an `if`, parentheses aside. Anywhere else, the call still returns `cond` and the hint is lost.

CGEN-32 `@unpredictable if c { }` marks the condition in the same way. The attribute applies only to an `if` statement, as `@likely` and `@unlikely` do.

### 3.7 Speculative devirtualization

CGEN-33 Kairo runs its own LLVM module pass, `spec-devirt`, over each Kairo translation unit at the start of the optimization pipeline, before the inliner.

CGEN-34 The pass `spec-devirt` runs at every level higher than `-O0`, but not under `-Os` or `-Oz`. The C and C++ compiles of kcc do not run it.

CGEN-35 The possible targets of a virtual call come from every vtable in the module with the same type. Pure and deleted virtuals are not targets.

CGEN-36 A call is versioned when it has more than one target, up to a fixed limit, and each target satisfies all of these:

a. It is defined in the module.

b. It has the signature of the call.

c. It is under a size limit.


CGEN-37 The most derived class is versioned first, and the body of the base itself last.

CGEN-38 These calls are never versioned:

a. A call site in a function that is optimized for size.

b. A `musttail` call.

c. A call with a pointer-authentication bundle.


CGEN-39 A versioned call compares the vtable pointer of the object with the address of each vtable. It does so when the vtables are few and the pointer is available as a value. Otherwise it compares the loaded slot with each target.

CGEN-40 The original indirect call stays as the fallback, so the rewrite works with an open hierarchy. A C++ subclass, a class that the translation unit does not see, and a vtable from a shared library take the indirect call.

CGEN-41 A call stays indirect when the vtables of its targets are in the module of another translation unit.

CGEN-42 A call site with one possible target is left to the speculative pass of LLVM itself. Kairo translation units enable that pass at every level higher than `-O0`, with `-fdevirtualize-speculatively`.

CGEN-43 `--disable-kairo-pass=spec-devirt` turns off both passes, so neither kind of site is versioned.

### 3.8 Safe pointers never null

CGEN-44 With `-fnonnull-safe-pointers`, these are handed to the backend as never null:

a. A safe `*T` parameter.

b. A returned `*T`.

c. A `*T` read from a field.


CGEN-45 A null test on a pointer of CGEN-44 folds away at every level higher than `-O0`. At `-O0`, a null that reaches one of these traps there.

CGEN-46 `-fnonnull-safe-pointers` does not change `*T?`, `unsafe *T` or types that depend on a generic parameter.

CGEN-47 `-fnonnull-safe-pointers` is off by default.

### 3.9 Kairo passes

#### 3.9.1 Kairo passes at fixed points

CGEN-48 Kairo runs LLVM passes of its own at fixed points of the pipeline of LLVM. `--print-kairo-passes` lists them, and `--disable-kairo-pass=<name>` removes one.

#### 3.9.2 Pass alloc-model

CGEN-49 `alloc-model` runs at the start of the pipeline, at every level higher than `-O0`.

CGEN-50 `alloc-model` tells LLVM which functions allocate and free, in two families:

a. The allocation and free functions of the runtime heap.

b. `kairo_global_alloc`, `kairo_global_alloc_zeroed` and `kairo_global_free`.


CGEN-51 A program provides the symbols of family b of CGEN-50 when it sets its allocator with `@global_allocator(A)`. In the file that defines them they are the code of `A`, which LLVM reads and inlines as any function.

CGEN-52 Both families of CGEN-50 are annotated only where the functions are declarations.

CGEN-53 Reallocations and in-place resizes are not marked.

RATIONALE: The frees are sized. To fold a free of a reallocated block into a free of the original sends a block to the wrong free.

CGEN-54 `alloc-model` leaves alone the scoped, arena and user allocators that are reached through an allocator scope.

CGEN-55 At every level higher than `-O0`, an allocation whose block nothing observes can be removed together with its free. `alloc-model` implements this language rule.

CGEN-56 A removed allocation cannot fail, so its null test folds to "not null". A global allocator that counts or logs its calls sees fewer of them than at `-O0`.

#### 3.9.3 Pass alloc-split

CGEN-57 `alloc-split` runs at the peephole point, at every level higher than `-O0` but not under `-Os` or `-Oz`. It skips generator bodies and functions that are optimized for size.

CGEN-58 `alloc-split` makes the facts of 3.9.2 reach a plain `@create` and `@destroy`, and the rest of the family that uses the current allocator.

CGEN-59 Each member of that family takes the global heap when no allocator scope is open. An allocation and its free in one function are therefore two tests of the scope stack.

CGEN-60 The pass copies the path on which no scope is open. On that copy, the allocation and its free are one annotated pair, which LLVM can remove. The path with a scope open is unchanged.

CGEN-61 `alloc-split` relies on allocator entry points that return with the scope stack as they found it. The `kairo_global_*` functions of a `@global_allocator` allocator shall leave the stack as they found it.

CGEN-62 A call of unknown effect between the two tests ends the copy, because a callee can return with a scope open.

CGEN-63 The size of a split is limited, per split and per function. A copied path holds an annotated allocation and no loop, and a test inside a loop is split within one iteration.

CGEN-64 `alloc-split` does not reach these:

a. An allocation whose size is not a compile-time constant.

b. An allocation and a free in different functions, as in the containers.

c. Any pair with an unknown call between the two.

#### 3.9.4 Pass guard-hoist

CGEN-65 `guard-hoist` runs at the peephole point, at every level higher than `-O0` and at every size level.

CGEN-66 For `guard-hoist`, a guard is a test of one condition whose failing side ends the program. A branch qualifies when both of its successors hold nothing but such a guard, and the failing sides end the program in the same way. The same way is the same instructions on the same operands, ending in `unreachable`.

CGEN-67 For a branch that qualifies under CGEN-66, the guard is tested once, before the branch.

EXAMPLE: A bounds-checked access can stand in both arms of an `if`, as `arr[k] = a` in one and `arr[k] = b` in the other. It then has one check, and LLVM can merge the arms and turn the branch into a select.

CGEN-68 Both arms fail in the same way under the same condition, so a failing access reports the same index and length.

CGEN-69 The failure that is kept for both arms has the merged debug location of the two arms.

#### 3.9.5 Pass ret-forward

CGEN-70 `ret-forward` runs at the peephole point, at every level higher than `-O0` and at every size level.

CGEN-71 `ret-forward` applies to a function that returns a result of two or more words, such as a panic result. An arm that ends in `return g()` returns the result of the call where the call is, instead of joining the other arms at one return.

CGEN-72 The call of CGEN-71 is then the last operation of its arm, so the backend can jump to it.

CGEN-73 An arm that builds its result in any other way than CGEN-71 describes keeps the join.

#### 3.9.6 Pass vec-stack

CGEN-74 `vec-stack` runs at the start point of the vectorizer, after inlining and before `strip-mine`. It runs at every level higher than `-O0`, but not under `-Os` or `-Oz`.

CGEN-75 `vec-stack` skips these functions:

a. A function that is optimized for size.

b. A naked function.

c. A generator body before its split.

d. A sanitized function.

e. A function with funclet exception handling.


CGEN-76 A module that defines the free entry point of an allocator, or the heap entry points of the vector, is left unchanged.

CGEN-77 `vec-stack` reserves a block in the frame for a local vector whose buffer satisfies both of these:

a. The function only reads, writes, compares, copies, grows and frees the buffer.

b. The buffer is passed only to callees that neither keep nor free it.


CGEN-78 The blocks of `vec-stack` take at most 256 frame bytes for each function.

CGEN-79 The first allocation of a vector of CGEN-77 takes the block when all of these hold:

a. The requested size fits.

b. The block is unused.

c. No allocator scope is open.


CGEN-80 Growth past the block copies the elements to a heap block of the capacity that the heap path chooses. A free of the frame block releases it. Every other path is unchanged.

CGEN-81 The size and capacity that a program observes, the order of destruction and panics are the same with `vec-stack` on or off.

CGEN-82 With `vec-stack`, a program sees fewer calls to its global allocator.

#### 3.9.7 Pass strip-mine

CGEN-83 `strip-mine` runs at the start point of the vectorizer, from `-O2`. It does not run when optimizing for size or with loop unrolling off.

CGEN-84 `strip-mine` unrolls a counted loop by `N`, with a remainder loop for the last `n % N` iterations. The loop satisfies all of these:

a. It has one exit, a constant start and step 1.

b. Its index, as `i % N` or `i & (N - 1)`, selects an element of a small local array.

c. `N` is from 2 to 16.


CGEN-85 In each unrolled copy of CGEN-84, the remainder is the constant lane.

CGEN-86 For CGEN-84, a signed remainder requires an index that is never negative.

#### 3.9.8 The passes and the linker's own pipeline

CGEN-87 Under link-time optimization, the passes run in the compile of each file, at the fixed points that 3.9.2, 3.9.3, 3.9.4, 3.9.5 and 3.9.6 give. The passes at the start point of the vectorizer run at the end of the thin pre-link.

CGEN-88 The pipeline of the linker itself runs none of the passes.

CGEN-89 A function with its own calling convention that another image may define is called through the global offset table.

That holds at every `-O` level, and such a call never goes through a lazy entry.
