# Kairo compiler specification

Document identifier: KS-TLC-0011  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: SPECINDEX  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What this directory specifies

This directory specifies the design of the Kairo compiler. The specification covers these subjects:

a. What each phase consumes and produces, and the invariants between the phases.

b. The rules and edge cases of semantic analysis.

c. The core that a checked program is lowered to.

d. What C++ code sees of a Kairo declaration.

e. The formats and command lines that other tools read or write.

The language reference (see 3.3) defines what a Kairo program means. Where this specification and the language reference disagree, the language reference states the intended behavior, and the disagreement is a defect.

## 3 Requirements

### 3.1 Pipeline

The diagram shows the phases of the compiler in their order, and beside each phase the page that specifies it.

```text
source (.k)
  -> lexing and preprocessing       Lexing.md
  -> parsing                        Parsing.md
  -> Sema
       import resolution            Imports.md
       expansion, verification,
       name resolution              NameResolution.md
       type resolution, chain
       binding                      TypeResolution.md
       expression typing            ExprTyping.md
       the typed checks             SemanticChecks.md
       lowering                     Lowering.md
  -> code generation                Codegen.md
  -> the backend: clang and LLVM    Codegen.md (Model)
  -> link                           Linking.md
```

KS-TLC-0009 specifies the order of the phases and the invariants between them.

### 3.2 Documents

#### 3.2.1 Front end

Table 1 lists the documents on the front end. The table names each document by its file, without the suffix `.md`.

TABLE 1. Front end

| Document | Contents |
|---|---|
| `Pipeline` (KS-TLC-0009) | Compilation phases, phase barriers, invariants |
| `Lexing` (KS-LEX-0001) | Source files, tokens, keywords, literals, the preprocessor, macros |
| `Parsing` (KS-SYN-0001) | Statement ends, the two passes, disambiguation, error recovery |
| `Grammar.ebnf` | The grammar in EBNF, generated from the tree-sitter grammar |

#### 3.2.2 Semantic analysis

Table 2 lists the documents on semantic analysis. The table names each document by its file, without the suffix `.md`.

TABLE 2. Semantic analysis

| Document | Contents |
|---|---|
| `Imports` (KS-SYN-0003) | Import forms, path resolution, overlays, re-exports, module pinning |
| `NameResolution` (KS-SYN-0004) | Expansion, verification, name resolution, lookup rules |
| `MemberLookup` (KS-TYP-0008) | Member lookup, extensions, inheritance |
| `TypeResolution` (KS-TYP-0005) | Type resolution, redeclaration merging, the late folding of `eval if`, chain binding |
| `ExprTyping` (KS-TYP-0001) | Expression typing, conversions, overload resolution |
| `SemanticChecks` (KS-TLC-0013) | The typed checks and effect propagation |
| `Ownership` (KS-MEM-0002) | Copy and move, move-only types, safe pointers |
| `ZeroSizedTypes` (KS-TYP-0007) | Which types have size 0, `void`, layout, addresses, what C++ sees |
| `RuntimeArrays` (KS-TYP-0003) | Arrays with a run-time length: type, storage, stack limit, parameters |
| `Generics` (KS-GEN-0002) | The instantiation model, specializations, instances, generics across modules |
| `Interfaces` (KS-GEN-0003) | Conformance, interface algebra, associated types |

#### 3.2.3 Lowering

Table 3 lists the documents on lowering. The table names each document by its file, without the suffix `.md`.

TABLE 3. Lowering

| Document | Contents |
|---|---|
| `Lowering` (KS-TLC-0007) | The core, the rules of lowering, the lowering families |
| `Nullables` (KS-TYP-0002) | `T?`: the type, null tests, nullness analysis |
| `Panic` (KS-ERR-0001) | The panic model, effect sets, propagation, C++ exceptions |
| `Eval` (KS-SYN-0002) | Compile-time evaluation |
| `ScriptMode` (KS-SYN-0005) | Top-level statements |
| `FormatStrings` (KS-TLC-0017) | How the holes of an f-string are formatted |

#### 3.2.4 Back end

Table 4 lists the documents on the back end. The table names each document by its file, without the suffix `.md`.

TABLE 4. Back end

| Document | Contents |
|---|---|
| `Codegen` (KS-TLC-0001) | Model of code generation, decisions of the backend, optimization passes of Kairo |
| `Witnesses` (KS-GEN-0004) | Calls through an interface bound |
| `SemaAgreement` (KS-TLC-0012) | The check that the backend binds each call as Sema chose |
| `Interop` (KS-FFI-0001) | FFI imports, type mapping, what C++ sees of Kairo, `kcc` |
| `Linking` (KS-TLC-0006) | What is linked, output shapes, how a sysroot is read |
| `ArchiveFormat` (KS-BLD-0001) | The KaTAR archive format |

#### 3.2.5 Driver, tools and infrastructure

Table 5 lists the documents on the driver, the tools and the infrastructure. The table names each document by its file, without the suffix `.md`.

TABLE 5. Driver, tools and infrastructure

| Document | Contents |
|---|---|
| `Driver` (KS-TLC-0002) | A run of the driver, flags, toolchain discovery, C and C++ inputs |
| `Diagnostics` (KS-DIA-0001) | Diagnostic codes, the registry, policy and rendering, backend diagnostics, fix-its |
| `LanguageServer` (KS-TLC-0005) | `kals`: the project file `kairo_compile.json` and the requests it answers |
| `SysRoot` (KS-BLD-0005) | `ksys`: target names, the layout of a sysroot, `SYSROOT.toml` |
| `BuildSystem` (KS-BLD-0002) | `build.py`, staged trees, LLVM, release packaging |
| `SelfHosting` (KS-BLD-0004) | The stages of the bootstrap and the fixed-point check |
| `Portability` (KS-TLC-0010) | Targets, the target CPU, standards compliance |

### 3.3 Language reference

The website holds the maintained language reference (https://www.kairolang.org/docs/language/), and `Docs/` holds a read-only mirror of it. The documents of this directory refer to its pages by name. Table 6 gives the file of each named page, without its suffix `.mdx`.

TABLE 6. Language reference

| Page | File |
|---|---|
| primitives, conversion classes | `primitives`, `conversion-lattice` |
| variables | `variables` |
| pointers | `pointers` |
| unsafe | `unsafe` |
| structures | `structures` |
| collections | `collections` |
| type system | `type-system` |
| classes, lifecycle | `classes`, `classes-lifecycle` |
| extends | `extends` |
| closures | `closures` |
| functions, parameter modes | `functions-parameters`, `functions-parameter-modes` |
| requires, where | `requires`, `where` |
| nullables | `nullables` |
| panic | `panic` |
| C++ exceptions | `c-cpp-exceptions` |
| eval | `eval` |
| imports, modules, scripts | `imports`, `modules` |
| interfaces | `interfaces`, `interfaces-requirements` |
| generics | `generics` |
| ownership | `ownership` |
| C and C++ interoperability | `c-cpp`, `c-cpp-*` |
| C and C++ ABI | `c-cpp-abi` |
| diagnostics | `diagnostics` |
| macros | `macros`, `macros-builtin` |

### 3.4 Conventions

SPECINDEX-1 A page describes the compiler as released, under default flags.

SPECINDEX-2 Every fact has one home, and the other documents link to it.
