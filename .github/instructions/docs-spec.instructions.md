---
applyTo: "Compiler/Spec/**,Docs/**,**/*.md,**/*.mdx,**/README*,.github/CONTRIBUTING.md,BUILD.md"
---

# Documentation and the specification

## Where documentation lives

- `Docs/` is a copy of the documentation repository and is replaced on every sync. Any change under `Docs/` in a pull request is a finding: the change belongs in the documentation repository.
- `Compiler/Spec/` is the compiler's specification, one page per subsystem (`README.md` is the index). It describes the design: the rules and their edge cases, what each phase consumes and produces, the formats a third party reads or writes (library files, `kairo_compile.json`, diagnostic codes, the command line), and what C++ code sees of a Kairo declaration.
- A change to a language rule, a flag, a diagnostic or a format updates its specification page in the same pull request.

## What the specification does not contain

A sentence that would go stale if the compiler were rewritten with the same design does not belong in `Compiler/Spec/`. Flag:

- source paths, and internal type, function, field or pass names;
- worklists, cache keys, pass order inside a phase, implementation plans;
- measurements (timings, memory), dates, commit hashes;
- status words (TODO, WIP, planned, not yet) and descriptions of unreleased features;
- how each construct is spelled for the backend.

The specification describes shipped behaviour. A page never refers to private material or leaves a gap where text was moved out.

## Register

- Specification: third person, present tense, one rule per sentence, defined terms, "must", "may", "is ill-formed". A rule with an exception states it.
- User documentation: second person allowed, the example first and the rule after. Every code block compiles with the released compiler. No promises ("soon", "for now", "currently"): a version is stated instead.
- Section length follows content.

## Banned in prose

- Characters: em dash, en dash, arrows (allowed inside code blocks and grammar productions), check and cross marks, emoji, bullet glyphs, curly quotes, the ellipsis character.
- Constructions: contrast for emphasis ("not just X but Y", "X, not Y" when nobody proposed Y); trailing participle clauses (", ensuring ...", ", allowing ...", ", making it ..."); lists of three by reflex; openers ("Note that", "It is worth noting", "Importantly", "In essence", "At a high level", "Under the hood", "Simply put", "In other words"); closers that restate the section ("In summary", "Overall").
- Words: robust, powerful, seamless, elegant, comprehensive, flexible, modern, rich, efficient without a number; leverage, utilize, delve, facilitate, streamline, empower; hedges ("generally", "typically", "in most cases") without the exception they hedge.
- In the specification: "Let's", "we'll", "Here's".
- Structure: bullets that all start with a bold lead-in and a colon; bold for emphasis inside a sentence; headings phrased as questions; headings named Summary, Conclusion, Key Takeaways, Why This Matters or Next Steps; Title Case on every heading; tables of fewer than three rows.

## How Kairo is described

Kairo is a compiler with its own front end and semantic analysis; clang and LLVM are its backend. Flag any sentence that would make a reader conclude Kairo is a source-to-source translator:

- "transpile", "transpiler", "source-to-source";
- "compiles to C++", "translates to C++", "lowers to C++", "becomes a C++ class";
- "emits C++", "generated C++", "the C++ output", "the equivalent C++", "the underlying C++";
- "under the hood";
- a Kairo feature explained by the C++ it corresponds to.

C and C++ appear where the subject is interop: importing C and C++, what a C++ caller sees of Kairo code, `#include "file.k"`, `kcc`, linking, ABI and standards citations.

## Other languages

Kairo is described on its own terms. Flag comparisons ("like X's", "similar to", "unlike C++", "inspired by", "borrowed from"), rankings ("safer than", "faster than", "simpler than") and criticism of another language or tool. Citations of standards and ABIs (C++ standard clauses, the Itanium ABI) and names of tools a reader must install are fine.

## Release notes

User-visible changes are recorded in the release notes of the release in progress as terse one-line entries; breaking changes go in their own section at the end.
