# Kairo compiler specification

This directory specifies the design of the Kairo compiler: what each phase consumes and produces and the invariants between the phases, the rules and edge cases of semantic analysis, the core that a checked program is lowered to, what C++ code sees of a Kairo declaration, and the formats and command lines that other tools read or write. What a Kairo program means is defined by the [language reference](#language-reference); where the two disagree, the language reference states the intended behaviour and the disagreement is a defect.

## Pipeline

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

The order of the phases and the invariants between them are specified in [Pipeline.md](Pipeline.md).

## Documents

### Front end

| Document | Contents |
|---|---|
| [Pipeline.md](Pipeline.md) | Compilation phases, phase barriers, invariants |
| [Lexing.md](Lexing.md) | Source files, tokens, keywords, literals, the preprocessor, macros |
| [Parsing.md](Parsing.md) | Statement ends, the two passes, disambiguation, error recovery |
| [Grammar.ebnf](Grammar.ebnf) | The grammar in EBNF, generated from the tree-sitter grammar |

### Semantic analysis

| Document | Contents |
|---|---|
| [Imports.md](Imports.md) | Import forms, path resolution, overlays, re-exports, module pinning |
| [NameResolution.md](NameResolution.md) | Expansion, verification, name resolution, lookup rules |
| [MemberLookup.md](MemberLookup.md) | Member lookup, extensions, inheritance |
| [TypeResolution.md](TypeResolution.md) | Type resolution, redeclaration merging, the late folding of `eval if`, chain binding |
| [ExprTyping.md](ExprTyping.md) | Expression typing, conversions, overload resolution |
| [SemanticChecks.md](SemanticChecks.md) | The typed checks and effect propagation |
| [Ownership.md](Ownership.md) | Copy and move, move-only types, safe pointers |
| [Generics.md](Generics.md) | The instantiation model, specializations, instances, generics across modules |
| [Interfaces.md](Interfaces.md) | Conformance, interface algebra, associated types |

### Lowering

| Document | Contents |
|---|---|
| [Lowering.md](Lowering.md) | The core, the rules of lowering, the lowering families |
| [Nullables.md](Nullables.md) | `T?`: the type, null tests, nullness analysis |
| [Panic.md](Panic.md) | The panic model, effect sets, propagation, C++ exceptions |
| [Eval.md](Eval.md) | Compile-time evaluation |
| [ScriptMode.md](ScriptMode.md) | Top-level statements |
| [FormatStrings.md](FormatStrings.md) | How the holes of an f-string are formatted |

### Back end

| Document | Contents |
|---|---|
| [Codegen.md](Codegen.md) | The model of code generation and where the backend decides; Kairo's own optimization passes |
| [Witnesses.md](Witnesses.md) | Calls through an interface bound |
| [SemaAgreement.md](SemaAgreement.md) | The check that the backend bound each call to the declaration that Sema chose |
| [Interop.md](Interop.md) | FFI imports, type mapping, what C++ sees of Kairo, `kcc` |
| [Linking.md](Linking.md) | What is linked, output shapes, how a sysroot is read |
| [ArchiveFormat.md](ArchiveFormat.md) | The KaTAR archive format |

### Driver, tools and infrastructure

| Document | Contents |
|---|---|
| [Driver.md](Driver.md) | A run of the driver, flags, toolchain discovery, C and C++ inputs |
| [Diagnostics.md](Diagnostics.md) | Diagnostic codes, the registry, policy and rendering, backend diagnostics, fix-its |
| [LanguageServer.md](LanguageServer.md) | `kals`: the project file `kairo_compile.json` and the requests it answers |
| [SysRoot.md](SysRoot.md) | `ksys`: target names, the layout of a sysroot, `SYSROOT.toml` |
| [BuildSystem.md](BuildSystem.md) | `build.py`, staged trees, LLVM, release packaging |
| [SelfHosting.md](SelfHosting.md) | The stages of the bootstrap and the fixed-point check |
| [Portability.md](Portability.md) | Targets, the target CPU, standards compliance |

## Language reference

The language reference is maintained on the website (https://www.kairolang.org/docs/language/) and mirrored read-only in `Docs/`. The documents here refer to its pages by name, and this table maps a name to its file.

| Page | File |
|---|---|
| primitives, conversion classes | `primitives.mdx`, `conversion-lattice.mdx` |
| variables | `variables.mdx` |
| pointers | `pointers.mdx` |
| unsafe | `unsafe.mdx` |
| structures | `structures.mdx` |
| classes, lifecycle | `classes.mdx`, `classes-lifecycle.mdx` |
| extends | `extends.mdx` |
| closures | `closures.mdx` |
| functions, parameter modes | `functions-parameter-modes.mdx` |
| requires, where | `requires.mdx`, `where.mdx` |
| nullables | `nullables.mdx` |
| panic | `panic.mdx` |
| C++ exceptions | `c-cpp-exceptions.mdx` |
| eval | `eval.mdx` |
| imports, modules, scripts | `imports.mdx`, `modules.mdx` |
| interfaces | `interfaces.mdx`, `interfaces-requirements.mdx` |
| generics | `generics.mdx` |
| ownership | `ownership.mdx` |
| C and C++ interoperability | `c-cpp.mdx`, `c-cpp-*.mdx` |
| C and C++ ABI | `c-cpp-abi.mdx` |
| diagnostics | `diagnostics.mdx` |
| macros | `macros.mdx`, `macros-builtin.mdx` |

## Conventions

- A page describes the compiler as released, under default flags.
- Every fact has one home; other documents link to it.
