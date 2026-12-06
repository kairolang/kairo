# Pipeline

## Overview

Semantic analysis (Sema) turns each parsed translation unit (TU) into a resolved, typed, checked and lowered tree that the backend takes ([Codegen.md](Codegen.md#model)). It runs once per Kairo TU of the build. A foreign TU (a C or C++ header) has no Sema run: its declarations come from clang already resolved.

A TU's progress through Sema is a state that only moves forward. The stages run in the order of the table, and each one ends by advancing the state.

| State | Reached after |
|---|---|
| parsed | parsing: every scope's symbol table is made and frozen, and out-of-line definitions are collected |
| imports resolved | import resolution: the TU's import overlay is made |
| expanded | expansion: the surface rewrites |
| verified | verification: the structural checks |
| names resolved | name resolution: name binding |
| types resolved | type resolution: types, redeclarations, late folds, the binding of member chains |
| typed | the typed checks, through conformance checking |
| checked | the late checks, after the panic-set barrier |
| lowered | lowering |
| instances enumerated | instance enumeration |
| complete | instance facts |

## Compilation phases

The driver runs Sema over every file of the build's import graph, after preprocessing and parsing ([Driver.md](Driver.md#driver-phases)).

The order is the import graph's: a module's Sema runs before that of any module that imports it. Three stages depend on it. Import resolution needs every source overlay complete before it folds re-exports. Between groups (below), type resolution reads an imported file's nodes only after that file's own type resolution has settled them. Expression typing reads the return type of an imported expression-bodied function, which that function's own TU filled.

The graph is cut into groups, one per strongly connected component of the import graph. Each group is placed after every group it imports, and otherwise in import order. With no import cycle every group is one TU. An import cycle is one group. How the preprocessor detects and reports a cycle (R058W, or R058E under `-fno-import-cycles`) is specified in [Lexing.md](Lexing.md).

The TUs of a group advance in lockstep up to the typed state, one phase across every member before the next, because each phase of one member reads what the same phase of another produced. Within type resolution, a member can read a node of another member before that member's own type resolution has reached it. After import resolution the group's re-exports are folded to a fixpoint. After the barrier ([The typed barrier](#the-typed-barrier)) each member runs the late checks, lowering and instance enumeration on its own. A member that a stage's hard stop ends goes no further, and the others continue. A member that only has errors is not stopped: it goes on to the next phase as a TU outside a cycle does, so a file reports the same diagnostics whether or not it sits in an import cycle.

### After Sema

Code generation runs per TU ([Codegen.md](Codegen.md)). Inside each TU's backend run, after the backend has checked a declaration and before it generates code for it, the Sema agreement check compares the backend's callee for each call with the declaration Sema chose ([SemaAgreement.md](SemaAgreement.md)). It is not a stop: a disagreement is counted, and it is reported as the warning I012W by a debug build of the compiler or under `-fsema-agreement`.

## Phase barriers

### Hard stops

The pipeline stops at a stage's gate when the TU has by then reported an error that is not contained. A contained error poisons only its own uses. The policy per stage:

| Stage | On error |
|---|---|
| import resolution, expansion, verification | stop before the next stage |
| name resolution | continue into type resolution. Name resolution poisons every name it could not bind, and type resolution over the rest of the TU is what gives declarations their types. An undeclared expression head (R020E) is contained, as a member miss (R025E) and import resolution's eager R016E are, so it alone does not stop expression typing, and the rest of the file keeps its types. Name resolution's other errors stop everything past type resolution. |
| type resolution | stop before the checks |
| the typed checks, the late checks | keep going; poisoned nodes carry the state. An error still keeps the TU out of lowering. |
| instance enumeration, instance facts | stop |

A syntax error stops the run after the parse, unless every syntax error of every file is an exact repair: the parser built the tree that the error's fix-it spells. Then the checks run too, the action fails after them, and no output is written.

Running checks or lowering over a tree whose names or types did not resolve produces cascade noise, so the resolution stages stop the pipeline. A construct that lowering cannot render is reported by a check, which keeps the TU out of lowering, so a failure to render inside lowering is an internal error. Lowering itself reports the errors of script statements (SC234E to SC237E) and the lints on values that are never mutated (SC224W, SC273W, SC274W, SC360W). This applies under `--type-check-only` too, which runs through lowering and instance enumeration.

### The typed barrier

The barrier between the typed state and the checked state is the one point where a TU waits for others. A panic set is the union of what a body raises and what its callees leave, and a callee is always in the caller's import closure (the set of an override or of a conformer is bounded by the declared set of the base or of the requirement). A TU's sets are therefore final once every TU it reaches through imports is typed ([Panic.md](Panic.md#effect-sets)). Each group reaches the typed state as a whole. Then every inferred set of the group is solved to one fixpoint ([SemanticChecks.md](SemanticChecks.md#effect-propagation), [Panic.md](Panic.md#the-solve)). Only then does any member run the late checks. In an acyclic graph this is one TU at a time, and a TU's lowering still runs before the next TU reaches the typed state.

A TU that did not reach the typed state takes no part in the solve and is not continued; a call into it says nothing about panics. A TU that reached the typed state with errors takes part, and its poisoned nodes are skipped.

## Invariants

The hard invariants of the pipeline.

| No. | Invariant |
|---|---|
| 1 | Frozen means frozen. A symbol table frozen at parse is never mutated by a later stage. A stage that must change one builds a new frozen table and replaces it. |
| 2 | One key space per TU. An interned name is meaningful only in its own TU. A lookup that crosses into another TU goes by spelling, and unqualified lookup consults the overlay of the TU the lookup started in. An out-of-line body of an imported member, the one lookup that starts in a foreign scope chain from this TU's code, also falls back to the lexical scope of the definition. |
| 3 | One error, one home. Each error has a home stage, listed in [Error homes](#error-homes). That table names the errors that a second stage also reports. |
| 4 | Parallelism boundary. Parsing is parallel. The front of Sema, import resolution through the typed checks before conformance checking, runs in parallel across import groups that do not import each other, each once its imports have finished all of their Sema. Everything from conformance checking on runs on one thread, one group at a time, in import order. Output does not depend on timing: every fact decided by its first writer is written in that one-thread order or keyed by it, each parallel phase hands over its files' diagnostics in a fixed file order ([Diagnostics.md](Diagnostics.md#order-guarantee)), and nothing that reaches output depends on a hash. The front of some groups never runs in parallel (the builtin library's TUs, and a TU that declares a specialization), a front can stop part way and finish on the one thread, and `--sema-threads=1` runs everything on one thread. |
| 5 | Dependent means deferred, not failed. A dependent type is marked, not resolved. The unknown state of an expression is the same rule on expressions. |
| 8 | Canonical identity is build-wide and cv-qualified: `const i32` and `i32` are two canonical types. |
| 10 | Builtin (primitive) types are not names: they are decided by token kind and live in no table. Clang builtins are foreign functions and are names ([Lookup rules](NameResolution.md#lookup-rules)). |
| 13 | Type resolution never resolves a foreign node; it reads what the node records, which import order has filled for every node outside the TU's own import cycle. Expression typing reads what a foreign declaration records (its return type, an inferred variable type) and never types a foreign body. |
| 14 | The representative of a redeclaration chain is the only identity. |
| 15 | The written cast target is the result type: `a as T` has type `T`, always. |
| 16 | Overload resolution selects one candidate for a call or reports an error ([ExprTyping.md](ExprTyping.md#ranking-and-tiebreaks)). |
| 17 | A generic parameter's regime is its declaration's: `<T>` opaque, `<T impl I>` and `<T derives B>` bounded. No regime is inferred from use ([TypeResolution.md](TypeResolution.md)). |
| 18 | A class definition is closed at its file. Its friends are its same-file extension scopes, and nothing in another file changes the definition. |
| 19 | An interface bound names every interface argument. |
| 20 | One namespace per declaration, derived and never stored per use. A declaration's C++ namespace follows from the scopes that enclose it and their module paths, and every TU of a build that needs the declaration computes the same path. |
| 21 | A declaration's C++ namespace is a function of its root's declared name, its path within that root, and any enclosing `module X { }` blocks: not the checkout directory, a flag, or the importer's spelling. The one exception is the first segment, which is renamed when its name is taken at the global scope of C++ ([Interop.md](Interop.md#names)). A pathless TU (outside every search directory and library) declares no root, so its namespace is its file stem; `main` is always the global one. A path segment is spelled as a C++ identifier the way the stem is: a segment that is a C++ keyword takes a trailing underscore. |
| 22 | Compiler-invented names come from one table. It holds the lang items, which are declarations a user could have written and which arrive through ordinary imports, and the names that no Kairo declaration spells. A user identifier with the reserved prefix `__kairo` is rejected (SC017E), and any other identifier that begins with two underscores draws SC005W. |
| 23 | Aliases are TU-local. An alias never appears in an exported interface; C++ consumers see canonical names only. |
| 24 | Class granularity. A class enters a TU's interface whole (every member declared) or not at all. |
| 25 | Bodies are out of line. A class definition contains no user-written function body, in its home TU too, so the definition is identical in every TU that sees it. A body is in its home TU only, except the bodies that are part of the interface: those of generics and of `inline` functions, which every TU and header that sees the declaration also carries, with the same text. |
| 26 | Kairo enumerates the instances it names at a use. Every such generic instantiation is enumerated by Sema, checked once against its bounds, and placed in its home TU. The backend instantiates the rest from the visible bodies: a member generic of a generic class, a record nested in a generic instance, what the taken branch of an `eval if` in a generic body uses, and what Kairo never names (a coroutine's promise, a C++ library algorithm that calls a Kairo comparator, a C++ host) ([Generics.md](Generics.md#instantiation-model)). |

### Error homes

Invariant 3 in full: the stage that reports each error.

| Error | Home |
|---|---|
| import existence, import ambiguity | import resolution; an ambiguity between header entities only is reported at the use, by name resolution or type resolution ([Imports.md](Imports.md#import-resolution)) |
| import access | name resolution, at binding |
| redefinition, conflicting kinds | name resolution, at declaration validation |
| function redefinition, signature disagreement, a default on an out-of-line definition | type resolution, at redeclaration merging; a second unguarded member of a generic `where` group is reported as a redefinition (R029E) by the typed checks |
| unresolved head; `Self` outside a type body in expression position | name resolution, at binding; a name declared only in a discarded deferred `eval if` branch is reported (R020E) by type resolution, at the late fold |
| unusable clang builtin (R057E) | name resolution, at binding |
| unknown type, arity, alias cycle, primitive misuse, no primary for a specialization, specialization redefinition, specialization after instantiation | type resolution |
| no member, wrong separator, member ambiguity, member of an unconstrained parameter | type resolution, at the binding of member chains; for a step that binds only once its base is typed, expression typing |
| literal fit, operand unification, no viable overload, ambiguous call, bad cast, branch join, return against signature, uninferrable declaration | expression typing |
| non-constant clang builtin argument (SC108E), builtin used as a value (SC109E) | expression typing |
| dependent conformance | conformance checking, at the outer use |
| access | the typed checks |
| a declaration-scope `eval if` on a type fact that reads a type parameter (SC132E), or that cannot be decided or waits on another forever (SC230E) | type resolution, at the late fold |

Two declarations in sibling branches of one deferred `eval if` are never a redefinition and never a redeclaration.
