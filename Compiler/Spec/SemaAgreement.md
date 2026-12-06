# Sema agreement

The Sema agreement check runs inside the backend's compile of one Kairo translation unit (TU). As the backend finishes checking each top-level declaration of the TU's stream, and before it generates code for that declaration, the check tests that the backend bound each call in it to the declaration Kairo's Sema chose.

The premise is that of [Codegen.md](Codegen.md#model): for a call that Sema binds, the stream names the callee Sema chose. A call that the backend binds differently is therefore a compiler bug: either code generation wrote the call in a way that left the backend a choice, or Kairo's overload resolution ranked wrongly. The check finds such a call before it reaches LLVM IR.

A disagreement is counted, and it is reported as the warning I012W by a debug build of the compiler or under `-fsema-agreement` ([Flags](#flags)). Compilation continues.

## What is checked

Callee agreement is checked for the calls that Sema bound to a function declaration and that code generation wrote as a call: free functions, methods, constructors, and operators lowered to calls. The table below lists the calls that are not compared.

How the backend found the callee is checked with it. Where both sides reached one declaration, the backend found it by argument-dependent lookup, and Sema's choice did not come only from argument-dependent lookup, the check reports a finding of kind `adl`. Where the callees differ, the finding is a callee disagreement, and its label says that the backend used argument-dependent lookup. A call that Sema found by argument-dependent lookup and that is written qualified agrees. On an operator call this test does not apply.

The check runs in three places:

- A Kairo TU's own stream is checked in that TU's compile.
- A generic or `inline` body that the build parses once for several TUs is checked at that parse. A finding there is attributed to the TU whose file holds the call, or to another TU of the build when no TU's file does.
- A Kairo file that a C++ file includes through `kcc` ([Interop.md](Interop.md#kcc)) is checked in the C++ file's parse. A finding is reported at the Kairo call after that compile, never against the C++ file. It is not cached and not in the summary count.

Not compared, and why:

| Call | Reason |
|---|---|
| in an unchecked generic body ([Generics.md](Generics.md#body-regimes)) | the backend resolves it per instance by design |
| through an interface witness | the backend's callee is the witness's member, not the requirement Sema bound |
| through a `fn` value, a deferred f-string hole, a dependent overload set | Sema bound no declaration |
| on a functor object | the call is not recorded for comparison |
| named through a base that is a type parameter | the backend choosing the argument's override is intended |
| a generator call in a `for` header | it may not be written as a call of the generator |
| a free imported operator written infix, `__builtin_expect`, `__builtin_assume`, `__builtin_unpredictable` | not written as a call |
| dependent, in a body that the build parses once for several TUs | its instances are made in TUs, which hold no record of the body's calls |
| to an operator, an implicit member, or a function whose C++ name is not its Kairo name | there is no proof of where the backend's callee is written; the call counts as agreed only when the callee's location falls inside Kairo's declaration, and as unchecked otherwise |
| bound to one of several declarations made by one macro invocation | functions one macro invocation declares share one position; a call bound to one of them carries the function's name, and among overloads its rank in the order the translation unit declares them, so a call the backend bound to another of them is reported |

Which specialization serves an instance is the backend's choice ([Generics.md](Generics.md)). A callee that is an explicit specialization of a function agrees with its primary template. Inside a generic instance, a callee that is a member of an explicit specialization of a class, or of an instance of a partial one, is counted as chosen per instance and is not a disagreement.

Implicit conversions are not compared: the conversion the backend applies to an argument is not tested against the one Kairo chose. Only the winner is compared, not how many candidates each side found viable.

## Diagnostic

I012W is reported at the call. For a callee disagreement it names the backend's callee, qualified and with its parameter types, and Kairo's by name, with a note at each declaration that has a source location. The label says whether the call was re-pointed or why not, and whether the backend found its callee by argument-dependent lookup. A finding of kind `adl` has its own message and one note. A finding is reported once per TU, and once per build for a call that several TUs walk (a generic or `inline` body written in each): when any of them left the call as the backend resolved it, the label says so.

A call whose callees differ is either re-pointed at Kairo's declaration or left as the backend resolved it. The label of I012W says which, and why a call was left. Kairo's declaration is searched for at most 8 times per TU; a later disagreement is reported and left. Its label says the search limit was reached. A finding of kind `adl` is never re-pointed. `-fno-sema-agreement-repair` turns re-pointing off ([Flags](#flags)).

A TU's findings are stored with its object and replayed by a build that reuses the object.

### Reported or counted

The check runs, and counts, in every build. It reports under `-fsema-agreement`. With neither flag given, a debug build of the compiler reports and a release build does not. Re-pointing does not depend on whether the check reports.

Whether a run reports is not part of what identifies a cached object: findings are stored either way, and a reporting run that reuses the object of a counting run reports its findings.

## Flags

| Flag | Default | Effect |
|---|---|---|
| `-fsema-agreement` | | the check reports (I012W), in any build |
| `-fno-sema-agreement` | | the check does not run |
| neither | | the check runs and counts; a debug build of the compiler reports, a release build does not |
| `-fsema-agreement-repair`, `-fno-sema-agreement-repair` | on | off: no call is re-pointed |

With `-v`, each compile that runs the check logs one line of counts: calls recorded, joined, agreed (and how many of those by range), dependent, chosen per instance, unchecked, unrecorded, found by argument-dependent lookup (and how many of those by Sema too), and disagreed.
