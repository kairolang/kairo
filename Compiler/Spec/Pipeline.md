# Pipeline

Document identifier: KS-TLC-0009  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: PIPELINE  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What semantic analysis does

Semantic analysis (Sema) turns each parsed translation unit into a resolved, typed, checked and lowered tree. The backend takes this tree, as KS-TLC-0001 1.0-w01 3.1 states. Sema runs once for each Kairo translation unit of the build. A foreign translation unit, which is a C or C++ header, has no Sema run: its declarations come from clang already resolved.

## 3 Requirements

### 3.1 States of a TU

PIPELINE-1 The progress of a translation unit through Sema is a state that only moves forward.

PIPELINE-2 The stages run in the order of table 1 in 3.1, and each stage ends by advancing the state.

TABLE 1. States of a translation unit

| State | Reached after |
|---|---|
| parsed | parsing |
| imports resolved | import resolution |
| expanded | expansion: the surface rewrites |
| verified | verification: the structural checks |
| names resolved | name resolution: name binding |
| types resolved | type resolution |
| typed | the typed checks, through conformance checking |
| checked | the late checks, after the panic-set barrier |
| lowered | lowering |
| instances enumerated | instance enumeration |
| complete | instance facts |

PIPELINE-3 In the state parsed, the symbol table of every scope is made and frozen, and the out-of-line definitions are collected.

PIPELINE-4 In the state imports resolved, the import overlay of the translation unit is made.

PIPELINE-5 Type resolution covers types, redeclarations, late folds and the binding of member chains.

### 3.2 Compilation phases

#### 3.2.1 Order of the import graph

PIPELINE-6 The driver runs Sema over every file of the import graph of the build, after preprocessing and parsing (see KS-TLC-0002 1.0-w01 3.1).

PIPELINE-7 The order of the runs is the order of the import graph. The Sema of a module runs before the Sema of any module that imports it.

PIPELINE-8 Three stages depend on the order of the import graph:

a. Import resolution needs every source overlay complete before it folds re-exports.

b. Between groups (see 3.2.2), type resolution reads nodes of an imported file only after the type resolution of that file.

c. Expression typing reads the return type of an imported expression-bodied function, which the translation unit of that function filled.

#### 3.2.2 Import groups

PIPELINE-9 The import graph is cut into groups, one for each strongly connected component of the graph.

PIPELINE-10 Each group is placed after every group that it imports, and otherwise in import order.

PIPELINE-11 With no import cycle, every group is one translation unit. An import cycle is one group.

KS-LEX-0001 specifies how the preprocessor detects and reports a cycle (`R058W`, or `R058E` under `-fno-import-cycles`).

PIPELINE-12 The translation units of a group advance in lockstep up to the typed state: one phase runs across every member before the next phase.

RATIONALE: Each phase of one member reads what the same phase of another member produced.

PIPELINE-13 Within type resolution, a member can read a node of another member before the type resolution of that other member reaches the node.

PIPELINE-14 After import resolution, the re-exports of the group are folded to a fixpoint.

PIPELINE-15 After the barrier (see 3.3.2), each member runs the late checks, lowering and instance enumeration on its own.

PIPELINE-16 A member that the hard stop of a stage ends goes no further, and the other members continue.

PIPELINE-17 A member that only has errors is not stopped: it goes on to the next phase as a translation unit outside a cycle does. A file therefore reports the same diagnostics whether or not it sits in an import cycle.

#### 3.2.3 After Sema

PIPELINE-18 Code generation runs for each translation unit, as KS-TLC-0001 specifies.

PIPELINE-19 The Sema agreement check runs inside the backend run of each translation unit. It runs after the backend checks a declaration and before the backend generates code for that declaration.

PIPELINE-20 The Sema agreement check compares the callee of the backend for each call with the declaration that Sema chose, as KS-TLC-0012 specifies.

PIPELINE-21 The Sema agreement check is not a stop: a disagreement is counted.

PIPELINE-22 A debug build of the compiler reports a disagreement as the warning `I012W`, and so does any build under `-fsema-agreement`.

### 3.3 Phase barriers

#### 3.3.1 Hard stops

PIPELINE-23 The pipeline stops at the gate of a stage when the translation unit has an error at that point that is not contained. A contained error poisons only its own uses.

PIPELINE-24 Table 2 in 3.3.1 gives the policy for each stage.

TABLE 2. Hard stops

| Stage | On an error |
|---|---|
| import resolution, expansion, verification | stop before the next stage |
| name resolution | continue into type resolution, as PIPELINE-25 to PIPELINE-27 state |
| type resolution | stop before the checks |
| the typed checks, the late checks | keep going, as PIPELINE-28 states |
| instance enumeration, instance facts | stop |

PIPELINE-25 Name resolution poisons every name that it cannot bind. Type resolution over the rest of the translation unit then gives the declarations their types.

PIPELINE-26 An undeclared expression head (`R020E`) is contained, as a member miss (`R025E`) and the eager `R016E` of import resolution are. It alone does not stop expression typing, and the rest of the file keeps its types.

PIPELINE-27 The other errors of name resolution stop everything past type resolution.

PIPELINE-28 After an error, the typed checks and the late checks keep going, and poisoned nodes carry the state. The error still keeps the translation unit out of lowering.

PIPELINE-29 A syntax error stops the run after the parse, unless every syntax error of every file is an exact repair. In an exact repair, the parser built the tree that the fix-it of the error spells.

PIPELINE-30 When every syntax error of every file is an exact repair, the checks run too, the action fails after them, and no output is written.

Checks or lowering over a tree whose names or types did not resolve produce cascade noise. The resolution stages therefore stop the pipeline.

PIPELINE-31 A check reports a construct that lowering cannot render, and that error keeps the translation unit out of lowering. A failure to render inside lowering is therefore an internal error.

PIPELINE-32 Lowering itself reports the errors of script statements (`SC234E` to `SC237E`) and the lints on values that are never mutated (`SC224W`, `SC273W`, `SC274W`, `SC360W`).

PIPELINE-33 PIPELINE-32 applies under `--type-check-only` too, which runs through lowering and instance enumeration.

#### 3.3.2 The typed barrier

PIPELINE-34 The barrier between the typed state and the checked state is the one point where a translation unit waits for others.

PIPELINE-35 A panic set is the union of what a body raises and what its callees leave.

PIPELINE-36 A callee is always in the import closure of the caller. The declared set of the base bounds the set of an override, and the declared set of the requirement bounds the set of a conformer.

PIPELINE-37 The sets of a translation unit are final once every translation unit that it reaches through imports is typed, as KS-ERR-0001 1.0-w01 3.2 states.

PIPELINE-38 Each group passes the barrier in these steps:

a. The group reaches the typed state as a whole.

b. Every inferred set of the group is solved to one fixpoint.

c. Only then does any member run the late checks.


KS-TLC-0013 1.0-w01 3.2 and KS-ERR-0001 1.0-w01 3.2.7 specify the solve.

PIPELINE-39 In an acyclic graph, one translation unit at a time passes the barrier. The lowering of a translation unit still runs before the next translation unit reaches the typed state.

PIPELINE-40 A translation unit that did not reach the typed state takes no part in the solve and is not continued. A call into it says nothing about panics.

PIPELINE-41 A translation unit that reached the typed state with errors takes part in the solve, and its poisoned nodes are skipped.

### 3.4 Invariants

#### 3.4.1 Hard invariants of the pipeline

PIPELINE-42 The hard invariants of the pipeline have the numbers that table 3 lists in 3.4.1.

TABLE 3. Hard invariants of the pipeline

| No. | Subject | Rules |
|---|---|---|
| 1 | frozen symbol tables | PIPELINE-43 |
| 2 | one key space for each translation unit | PIPELINE-44 to PIPELINE-46 |
| 3 | one error, one home | PIPELINE-47 |
| 4 | the boundary of parallel work | PIPELINE-48 to PIPELINE-54 |
| 5 | dependent types and expressions | PIPELINE-55 |
| 8 | canonical identity | PIPELINE-56 |
| 10 | builtin types and clang builtins | PIPELINE-57 and PIPELINE-58 |
| 13 | foreign nodes | PIPELINE-59 and PIPELINE-60 |
| 14 | redeclaration chains | PIPELINE-61 |
| 15 | the target of a cast | PIPELINE-62 |
| 16 | overload resolution | PIPELINE-63 |
| 17 | the regime of a generic parameter | PIPELINE-64 |
| 18 | the definition of a class | PIPELINE-65 |
| 19 | the arguments of an interface bound | PIPELINE-66 |
| 20 | one namespace for each declaration | PIPELINE-67 |
| 21 | the C++ namespace | PIPELINE-68 to PIPELINE-74 |
| 22 | names that the compiler invents | PIPELINE-75 to PIPELINE-77 |
| 23 | aliases | PIPELINE-78 |
| 24 | class granularity | PIPELINE-79 |
| 25 | bodies out of line | PIPELINE-80 and PIPELINE-81 |
| 26 | enumerated instances | PIPELINE-82 and PIPELINE-83 |

PIPELINE-43 A later stage never mutates a symbol table that is frozen at parse. A stage that changes one builds a new frozen table and replaces it.

PIPELINE-44 Each translation unit has one key space: an interned name has a meaning only in its own translation unit.

PIPELINE-45 A lookup that crosses into another translation unit goes by spelling. Unqualified lookup consults the overlay of the translation unit in which the lookup started.

PIPELINE-46 The lookup for an out-of-line body of an imported member also falls back to the lexical scope of the definition. It is the one lookup that starts in a foreign scope chain from the code of this translation unit.

PIPELINE-47 Each error has a home stage, which 3.4.2 lists. The list names the errors that a second stage also reports.

PIPELINE-48 Parsing is parallel.

PIPELINE-49 The front of Sema is import resolution through the typed checks before conformance checking. It runs in parallel across import groups that do not import each other, each once its imports finish all of their Sema.

PIPELINE-50 Everything from conformance checking on runs on one thread, one group at a time, in import order.

PIPELINE-51 Output does not depend on timing, because all of these hold:

a. Every fact that its first writer decides is written in that one-thread order or keyed by it.

b. Each parallel phase hands over the diagnostics of its files in a fixed file order (see KS-DIA-0001 1.0-w01 3.4.2).

c. Nothing that reaches output depends on a hash.


PIPELINE-52 The front of some groups never runs in parallel: the translation units of the builtin library, and a translation unit that declares a specialization.

PIPELINE-53 A front can stop part way and finish on the one thread.

PIPELINE-54 Under `--sema-threads=1`, everything runs on one thread.

PIPELINE-55 Dependent means deferred, not failed: a dependent type is marked, not resolved. The unknown state of an expression is the same rule on expressions.

PIPELINE-56 Canonical identity is build-wide and cv-qualified: `const i32` and `i32` are two canonical types.

PIPELINE-57 Builtin (primitive) types are not names: the token kind decides them, and they live in no table.

PIPELINE-58 The builtins of clang are foreign functions and are names, as KS-SYN-0004 1.0-w01 3.4 states.

PIPELINE-59 Type resolution never resolves a foreign node. It reads what the node records, which import order filled for every node outside the import cycle of the translation unit.

PIPELINE-60 Expression typing reads what a foreign declaration records (its return type, an inferred variable type) and never types a foreign body.

PIPELINE-61 The representative of a redeclaration chain is the only identity.

PIPELINE-62 The written cast target is the result type: `a as T` has type `T`, always.

PIPELINE-63 Overload resolution selects one candidate for a call or reports an error, as KS-TYP-0001 1.0-w01 3.3.2 states.

PIPELINE-64 The regime of a generic parameter is the regime of its declaration: `<T>` opaque, `<T impl I>` and `<T derives B>` bounded. No regime is inferred from use, as KS-TYP-0005 states.

PIPELINE-65 A class definition is closed at its file. Its friends are its extension scopes in the same file, and nothing in another file changes the definition.

PIPELINE-66 An interface bound names every interface argument.

PIPELINE-67 Each declaration has one namespace, derived and never stored for each use. The C++ namespace of a declaration follows from the scopes that enclose it and their module paths. Every translation unit of a build that needs the declaration computes the same path.

PIPELINE-68 The C++ namespace of a declaration is a function of these three:

a. The declared name of its root.

b. The path of the declaration within that root.

c. Any enclosing `module X { }` blocks.


PIPELINE-69 The C++ namespace of a declaration does not depend on the checkout directory, a flag, or the spelling of the importer.

PIPELINE-70 The first segment of a C++ namespace is the one exception to PIPELINE-68. The segment is renamed when its name is taken at the global scope of C++ (see KS-FFI-0001 1.0-w01 3.3.3).

PIPELINE-71 A translation unit with no path, which is outside every search directory and library, declares no root. Its namespace is its file stem.

PIPELINE-72 A `main` in the scope of a file is the function `ns::main` of its module.

PIPELINE-73 Only a file that the command line names writes the global `main` of C++, and this global `main` calls `ns::main`, as KS-SYN-0003 states.

PIPELINE-74 A path segment is spelled as a C++ identifier the way the stem is: a segment that is a C++ keyword takes a trailing underscore.

PIPELINE-75 The names that the compiler invents come from one table. The table holds the lang items and the names that no Kairo declaration spells.

PIPELINE-76 The lang items are declarations that a program could write, and they arrive through ordinary imports.

PIPELINE-77 An identifier of a program with the reserved prefix `__kairo_` is rejected (`SC017E`). Any other identifier that begins with two underscores draws `SC005W`.

PIPELINE-78 Aliases are local to a translation unit. An alias never appears in an exported interface, and C++ consumers see canonical names only.

PIPELINE-79 A class enters the interface of a translation unit whole, with every member declared, or not at all.

PIPELINE-80 Bodies are out of line. A class definition contains no function body that the program writes, in its home translation unit too. The definition is therefore identical in every translation unit that sees it.

PIPELINE-81 A body is in its home translation unit only, except the bodies that are part of the interface: those of generics and of `inline` functions. Every translation unit and header that sees such a declaration also carries its body, with the same text.

PIPELINE-82 Sema enumerates every generic instantiation that Kairo names at a use. Each one is checked once against its bounds and placed in its home translation unit.

PIPELINE-83 The backend instantiates the rest from the visible bodies:

a. A member generic of a generic class.

b. A record nested in a generic instance.

c. What the taken branch of an `eval if` in a generic body uses.

d. What Kairo never names.


Kairo never names the promise of a coroutine, a C++ library algorithm that calls a Kairo comparator, or a C++ host, for example. KS-GEN-0002 1.0-w01 3.1 specifies the instantiation model.

#### 3.4.2 Error homes

PIPELINE-84 Each error of table 4 in 3.4.2 has the home that the table gives, as PIPELINE-47 states.

TABLE 4. Error homes

| Error | Home |
|---|---|
| import existence, import ambiguity | import resolution, except as PIPELINE-85 states |
| import access | name resolution, at binding |
| redefinition, conflicting kinds | name resolution, at declaration validation |
| function redefinition, signature disagreement | type resolution, at redeclaration merging, and PIPELINE-86 |
| a default on an out-of-line definition | type resolution, at redeclaration merging |
| unresolved head | name resolution, at binding, except as PIPELINE-87 states |
| `Self` outside a type body in expression position | name resolution, at binding |
| unusable clang builtin (`R057E`) | name resolution, at binding |
| unknown type, arity, alias cycle, primitive misuse | type resolution |
| no primary for a specialization | type resolution |
| specialization redefinition, specialization after instantiation | type resolution |
| no member, wrong separator, member ambiguity | type resolution or expression typing, as PIPELINE-88 states |
| member of an unconstrained parameter | type resolution or expression typing, as PIPELINE-88 states |
| literal fit, operand unification, no viable overload, ambiguous call | expression typing |
| bad cast, branch join, return against signature, uninferrable declaration | expression typing |
| clang builtin argument that is not constant (`SC108E`) | expression typing |
| builtin used as a value (`SC109E`) | expression typing |
| dependent conformance | conformance checking, at the outer use |
| access | the typed checks |
| declaration-scope `eval if` on a type fact (`SC132E`, `SC230E`) | type resolution, at the late fold, as PIPELINE-89 states |
| two member specializations that overlap (`SC333E`) | the driver, after the last import group, as PIPELINE-90 states |

PIPELINE-85 An ambiguity between header entities only is reported at the use, by name resolution or type resolution (see KS-SYN-0003 1.0-w01 3.4).

PIPELINE-86 The typed checks report a second unguarded member of a generic `where` group as a redefinition (`R029E`).

PIPELINE-87 Type resolution reports a name declared only in a discarded deferred `eval if` branch (`R020E`), at the late fold.

PIPELINE-88 Type resolution reports the error at the binding of member chains. Expression typing reports it for a step that binds only once its base is typed.

PIPELINE-89 A declaration-scope `eval if` on a type fact is an error in these cases:

a. The type fact reads a type parameter (`SC132E`).

b. The type fact cannot be decided (`SC230E`).

c. The type fact waits on another one forever (`SC230E`).


PIPELINE-90 Two member specializations that overlap for one instance and argument list are `SC333E`, as KS-GEN-0002 1.0-w01 3.2.3 states.

PIPELINE-91 Two declarations in sibling branches of one deferred `eval if` are never a redefinition and never a redeclaration.
