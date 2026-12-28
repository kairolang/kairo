# Sema agreement

Document identifier: KS-TLC-0012  
Issue: 1.0-w01  
Date: 2026-12-22  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: AGREE  
Status: implemented (kairo 0.3.5).

## 2 Scope

### 2.1 The check and its premise

The Sema agreement check runs inside the compile that the backend does for one Kairo translation unit. The check looks at each top-level declaration in the stream of that unit. It runs after the backend finishes checking the declaration and before the backend generates code for the declaration. The check tests that the backend bound each call in the declaration to the declaration that Kairo's Sema chose.

The premise is that of KS-TLC-0001 1.0-w01 3.1: for a call that Sema binds, the stream names the callee that Sema chose. A call that the backend binds differently is therefore a compiler bug. Either code generation wrote the call in a way that left the backend a choice, or Kairo's overload resolution ranked wrongly. The check finds such a call before the call reaches the intermediate representation of LLVM.

The check counts a disagreement. A debug build of the compiler, or a run with `-fsema-agreement`, reports the disagreement as the warning `I012W` (see 3.2). Compilation continues.

## 3 Requirements

### 3.1 What is checked

#### 3.1.1 Callee agreement

AGREE-1 The check compares the callee of each call that Sema bound to a function declaration and that code generation wrote as a call.

AGREE-2 The calls of AGREE-1 are calls of free functions, of methods and of constructors, and operators that are lowered to calls.

Table 1 in 3.1.3 lists the calls that the check does not compare.

AGREE-3 The check also tests how the backend found the callee of a call.

AGREE-4 The check reports a finding of kind `adl` when all of these hold:

a. Both sides reached one declaration.

b. The backend found the declaration by argument-dependent lookup.

c. The choice of Sema did not come only from argument-dependent lookup.

d. The call is not an operator call.


AGREE-5 Where the callees of the two sides differ, the finding is a callee disagreement.

AGREE-6 When the backend found the callee of a callee disagreement by argument-dependent lookup, the label of the finding says so.

AGREE-7 A call that Sema found by argument-dependent lookup and that is written qualified agrees.

#### 3.1.2 Where the check runs

AGREE-8 The check runs in these three places:

a. In the compile of a Kairo translation unit, the check reads the stream of that unit.

b. In the one parse that the build does for more than one unit, it reads a generic or `inline` body.

c. In the parse of a C++ file, it reads each Kairo file that the C++ file includes through `kcc`.


KS-FFI-0001 1.0-w01 3.4 states how a C++ file includes a Kairo file through `kcc`.

AGREE-9 A finding in a body that the build parses once for more than one translation unit belongs to the unit whose file holds the call.

AGREE-10 When no translation unit has the file that holds the call of AGREE-9, the finding belongs to another unit of the build.

AGREE-11 A finding in a Kairo file that a C++ file includes is reported at the Kairo call, after the compile of the C++ file.

AGREE-12 A finding in a Kairo file that a C++ file includes is never reported against the C++ file.

AGREE-13 A finding in a Kairo file that a C++ file includes is not cached, and the summary count does not hold it.

#### 3.1.3 Calls that are not compared

AGREE-14 The check does not compare the calls that table 1 lists in 3.1.3.

TABLE 1. Calls that are not compared

| Call | Reason |
|---|---|
| in an unchecked generic body | the backend resolves it for each instance by design |
| through an interface witness | the backend and Sema name different declarations, as AGREE-15 states |
| through a `fn` value | Sema bound no declaration |
| through a deferred f-string hole | Sema bound no declaration |
| through a dependent overload set | Sema bound no declaration |
| on a functor object | the call is not recorded for comparison |
| named through a base that is a type parameter | the backend chooses the override of the argument, as intended |
| of a generator, in a `for` header | the written form can differ from a call of the generator |
| of a free imported operator, written infix | not written as a call |
| `__builtin_expect`, `__builtin_assume`, `__builtin_unpredictable` | not written as a call |
| dependent, in a body of AGREE-9 | its instances have no record, as AGREE-16 states |
| to a callee of AGREE-17 | no proof of the place of the callee, as AGREE-17 states |

KS-GEN-0002 1.0-w01 3.1.2 states which generic bodies are unchecked.

AGREE-15 For a call through an interface witness, the callee of the backend is the member of the witness. It is not the requirement that Sema bound.

AGREE-16 The instances of a body that the build parses once are made in translation units that hold no record of the calls in that body.

AGREE-17 There is no proof of where the callee of the backend is written when the callee is one of these:

a. An operator.

b. An implicit member.

c. A function whose C++ name is not its Kairo name.


AGREE-18 A call to a callee of AGREE-17 counts as agreed only when the location of the callee falls inside the declaration of Kairo. Otherwise the call counts as unchecked.

AGREE-19 The functions that one macro invocation declares share one position.

AGREE-20 A call bound to one of the functions that one macro invocation declares carries the name of the function. Among overloads, the call also carries the rank of the function in the order in which the translation unit declares them.

AGREE-21 The check reports a call that the backend bound to another function of the same macro invocation than the one that Kairo's Sema chose.

#### 3.1.4 Specialization, implicit conversions and candidates

AGREE-22 The backend chooses which specialization serves an instance.

KS-GEN-0002 1.0-w01 3.1 states how a generic is instantiated.

AGREE-23 A callee that is an explicit specialization of a function agrees with its primary template.

AGREE-24 Inside a generic instance, a callee counts as chosen per instance, and is not a disagreement, when it is one of these:

a. A member of an explicit specialization of a class.

b. A member of an instance of a partial specialization of a class.


AGREE-25 The check does not test the conversion that the backend applies to an argument against the conversion that Kairo chose.

AGREE-26 The check compares only the winner of overload resolution, and not how many candidates each side found viable.

### 3.2 Diagnostic

#### 3.2.1 The warning I012W

AGREE-27 The warning `I012W` is reported at the call.

AGREE-28 For a callee disagreement, `I012W` names the callee of the backend, qualified and with its parameter types. It names the callee of Kairo by its name.

AGREE-29 For a callee disagreement, `I012W` has a note at each of the two declarations that has a source location.

AGREE-30 For a callee disagreement, the label of `I012W` says these things:

a. It says whether the call was re-pointed, and if not, why not.

b. It says whether the backend found its callee by argument-dependent lookup.


AGREE-31 A finding of kind `adl` has its own message and one note.

AGREE-32 A finding is reported once for each translation unit.

AGREE-33 A finding for a call in a generic or `inline` body written in more than one translation unit is reported once for each build.

AGREE-34 When at least one translation unit left a call as the backend resolved it, the label of the finding says so.

#### 3.2.2 Re-pointing a call

AGREE-35 A call whose callees differ is either re-pointed at the declaration of Kairo or left as the backend resolved it.

AGREE-36 The label of `I012W` says whether the call was re-pointed or left, and why a call was left.

AGREE-37 The check searches for the declaration of Kairo at most 8 times for each translation unit.

AGREE-38 After the limit of AGREE-37, the check reports a disagreement and leaves the call. The label then says that the search limit was reached.

AGREE-39 A finding of kind `adl` is never re-pointed.

AGREE-40 The flag `-fno-sema-agreement-repair` turns re-pointing off.

#### 3.2.3 Reported or counted

AGREE-41 The check runs, and counts, in every build that does not have `-fno-sema-agreement`.

AGREE-42 The check reports in a build with `-fsema-agreement`.

AGREE-43 With neither `-fsema-agreement` nor `-fno-sema-agreement`, a debug build of the compiler reports and a release build does not.

AGREE-44 Re-pointing does not depend on whether the check reports.

#### 3.2.4 Findings stored with an object

AGREE-45 The findings of a translation unit are stored with its object. A build that reuses the object reports them again.

AGREE-46 Whether a run reports is not part of what identifies a cached object.

AGREE-47 Findings are stored whether or not the run reports. A run that reports and that reuses the object of a run that only counts reports the findings of that object.

### 3.3 Flags

AGREE-48 The flags that table 2 lists in 3.3 control the check.

TABLE 2. Flags

| Flag | Default | Effect |
|---|---|---|
| `-fsema-agreement` | | the check reports `I012W`, in any build |
| `-fno-sema-agreement` | | the check does not run |
| neither of the two | | the check runs and counts, and reports as AGREE-43 states |
| `-fsema-agreement-repair`, `-fno-sema-agreement-repair` | on | off: no call is re-pointed |

AGREE-49 With `-v`, each compile that runs the check logs one line with these counts of calls:

a. The recorded calls.

b. The joined calls.

c. The agreed calls, and how many of them agreed by range.

d. The dependent calls.

e. The calls chosen per instance.

f. The unchecked calls.

g. The unrecorded calls.

h. The calls that the backend found by argument-dependent lookup, and how many of them Sema found so too.

i. The calls that disagreed.
