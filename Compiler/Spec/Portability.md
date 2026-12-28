# Portability

Document identifier: KS-TLC-0010  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: PORT  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Choice of a target and external standards

This page specifies how the compiler chooses and describes a target, and which external standards the compiler follows. These other pages specify related subjects:

a. KS-TLC-0002 1.0-w01 3.3 specifies the discovery of the toolchain.

b. KS-TLC-0006 1.0-w01 3.5 and KS-BLD-0005 1.0-w01 specify sysroots.

c. KS-BLD-0002 1.0-w01 specifies how the compiler is built for each host.

The meaning of a type or of a foreign signature on a target is language semantics. The language reference defines it, on its pages about primitives, the conversion lattice and the C and C++ ABI.

## 3 Requirements

### 3.1 Targets

#### 3.1.1 Effective triple

PORT-1 The compiler takes every decision that depends on the target from one triple, the *effective triple*.

PORT-2 The compiler forms the effective triple in these steps:

a. If `--target` is given, take the canonical form of its triple. Otherwise, take the default triple (see 3.1.2).

b. If `-m32` or `-m64` is given, rewrite the architecture to its 32-bit or 64-bit variant.

c. Normalize the result.


KS-TLC-0002 1.0-w01 3.3.5 specifies the canonical form of a triple. For example, `-m32` rewrites `x86_64` to `i386`.

PORT-3 The width of a pointer follows the ABI, also when `--mabi` names the ABI.

PORT-4 The ABI x32 and the ABI n32 of `mips64` have pointers of 4 bytes and a `usize` of 4 bytes.

#### 3.1.2 Default triple

PORT-5 The default triple takes the architecture and the operating system of the host, with a C library that the toolchain ships. Table 1 lists the default triples in 3.1.2.

TABLE 1. Default triple

| Host | Default triple |
|---|---|
| Linux with the glibc loader | `<arch>-unknown-linux-gnu`, built against the glibc 2.31 sysroot |
| Linux without the glibc loader | `<arch>-unknown-linux-musl` |
| 32-bit Arm Linux | the Linux triple with the float ABI of the compiler's own triple |
| Windows | `<arch>-pc-windows-gnu` |
| any other host | the triple of the host, unchanged |

On 32-bit Arm Linux the environment is `gnueabi` or `musleabi` where the compiler's own triple is soft-float, else `gnueabihf` or `musleabihf`.

PORT-6 A program that is built against the glibc 2.31 sysroot runs on that glibc and on later ones.

PORT-7 The default triple of a Windows host never has the environment `msvc`.

PORT-8 The flag `--native` uses the same triple as a build without it. The libraries of the host take the place of the bundled sysroot.

KS-TLC-0002 1.0-w01 3.3.5 specifies `--native`.

PORT-9 The vendor of the default triple of a Linux host is always `unknown` and never the vendor of the host.

The vendor of the host is `pc` on many distributions. The bundled sysroots and their directories of the compiler runtime have `unknown` in their names, the spelling that clang treats as canonical. Another build system that links for the target of Kairo therefore finds them.

#### 3.1.3 Types f80 and long double

PORT-10 The type `f80` is the `long double` of the C ABI of the target. It exists exactly where that `long double` is the x87 extended format.

The existence of `f80` depends on the ABI and not on the hardware. The target `x86_64-windows-msvc` has x87 hardware and a binary64 `long double`.

PORT-11 On a target without `f80`, the type is `P003E` at its spelling. The diagnostic names the Kairo type that equals the `long double` of the target, where there is one.

That type is `f64` for a binary64 `long double` and `f128` for a binary128 `long double`.

PORT-12 The compiler never substitutes another type for `f80`.

PORT-13 The limits of `f80`, such as `f80::MAX`, exist exactly where `f80` exists, and are `P003E` elsewhere.

#### 3.1.4 Codegen targets

PORT-14 The bundled LLVM has 16 backends and the experimental Xtensa backend. The LLVM names of the 16 are `X86`, `AArch64`, `ARM`, `RISCV`, `WebAssembly`, `PowerPC`, `SystemZ`, `Mips`, `LoongArch`, `Sparc`, `AVR`, `MSP430`, `BPF`, `NVPTX`, `AMDGPU` and `SPIRV`.

PORT-15 A backend for a target does not imply a sysroot for it. `ksys` builds a sysroot on first use, for each target that its inputs cover.

KS-BLD-0005 1.0-w01 specifies `ksys`.

#### 3.1.5 Codes that target resolution reports

PORT-16 The resolution of the target reports the codes that table 2 lists in 3.1.5, among others.

TABLE 2. Codes that the resolution of the target reports

| Code | When |
|---|---|
| `P003E` | a primitive type, such as `f80`, does not exist on the target |
| `P004F` | the triple is unknown |
| `P005F` | an info query cannot construct the target machine |
| `P006E` | `--mcpu` names a processor that the target does not have |
| `P006E` | `--mcpu native` is given with `--target` |
| `P006E` | `--mtune native` is given for a target of another architecture |
| `P006E` | `--march` names an unknown processor on x86 |
| `P007E` | a bundled sysroot is malformed |
| `P008W` | a root or a sysroot is not found |

In the row on `--mtune native`, the other architecture is one that differs from that of the host.

#### 3.1.6 Target CPU

PORT-17 The compiler decides the processor of a compile once. The decision holds for Kairo code, for C and C++ inputs and for the objects of the runtime.

PORT-18 The processor of a compile is the one that table 3 lists in 3.1.6.

TABLE 3. Processor of a compile

| Build | Processor |
|---|---|
| `--march` or `--mcpu` given | what the flag names |
| `--mcpu native` given | the processor of the host |
| `--mcpu baseline` given | the default processor of the target, on the host as well |
| `--target` given without a processor flag | the default processor of the target |
| no such flag, x86-64 host | the x86-64 level of PORT-22 |
| no such flag, AArch64 host | the processor of the host and its features |
| no such flag, any other host | the default processor of the target |
| `-m32` or `-m64` leaves the host architecture | the default processor of the target |

In table 3, a processor flag is `--march` or `--mcpu`, and "no such flag" means neither a processor flag nor `--target`. The last row also holds only without these flags. The processor that the table names for an x86-64 host or an AArch64 host without these flags is the *host processor default*.

PORT-19 The flag `--mcpu` names the processor alone. It wins over `--march` for the processor.

PORT-20 The flag `--mcpu native` with `--target` is `P006E`.

PORT-21 The default processor of an x86-64 target is `x86-64` with generic tuning.

PORT-22 The host processor default on x86-64 is the highest of the levels `x86-64-v2`, `x86-64-v3` and `x86-64-v4` that the host has, else `x86-64`.

PORT-23 The host processor default on x86-64 tunes for the processor of the host, unless `--mtune` names another processor.

PORT-24 An x86-64 level counts only on top of the next lower level, and only when the host has its whole feature set.

PORT-25 The host processor default on x86-64 is the level, not the exact model of the host. The program therefore runs on every processor of that level.

PORT-26 A build with `--target` never follows the processor of the host, also when the triple is that of the host.

RATIONALE: The host says nothing about the machine that runs the program of a build with `--target`.

PORT-27 The flag `--mcpu baseline` builds a program for other machines. On x86-64, the flag `--march=x86-64` does so too.

PORT-28 The flag `--mtune native` tunes for the processor of the host. A build with `--target` for the architecture of the host takes the flag as well.

RATIONALE: Tuning changes no result of the program.

PORT-29 The flag `--mtune native` is `P006E` for a target of another architecture than that of the host.

PORT-30 On the host as well, `kcc` uses the default processor of the target unless `-march` or `-mcpu` is given. This is the rule of clang.

PORT-31 The flag `--print-target-info` labels the processor by its source, as table 4 lists in 3.1.6.

TABLE 4. Labels of the processor in `--print-target-info`

| Source of the processor | Label |
|---|---|
| `--mcpu` | `CPU` |
| the host processor default | `Host CPU`, with `Tune CPU` under it where they differ |
| the default processor of the target | `Default CPU` |

#### 3.1.7 Function target features

The *level* of a build is the set of processor features of its compile. The level of a file is the level of the build, plus the features of `@set_file_target` in that file.

PORT-32 The attribute `@target("f1,f2")` builds one function with processor features that the level of the build does not have.

PORT-33 The attribute `@set_file_target("f1,f2")`, as the first item of a file, builds every function of the file with those features.

PORT-34 The string of either attribute names features of the backend for the target architecture. An element can also be `arch=<level>`, a named level that stands for its features.

PORT-35 The named levels are those that table 5 lists in 3.1.7. 32-bit ARM, PowerPC and the `mips` architectures have none.

TABLE 5. Named levels of each architecture

| Architecture | Levels |
|---|---|
| x86 | `x86-64`, `x86-64-v2`, `x86-64-v3`, `x86-64-v4` |
| AArch64 | `armv8-a` to `armv9.7-a` |
| RISC-V | `rvi20u64`, `rva20u64`, `rva22u64`, `rva23u64`, `rvb23u64`, `rvi20u32` |
| WebAssembly | `mvp`, `lime1` |
| LoongArch | `la64v1.0`, `la64v1.1` |
| s390x | `arch8` to `arch15` |

The levels of RISC-V are its profiles.

PORT-36 A feature or a level that the architecture does not have is `SC144E`.

PORT-37 The attribute `@target` only adds features.

PORT-38 A function is built with the features of the level of its file, the features of its own `@target`, and the features that these imply.

PORT-39 A call from a function that lacks a feature of the callee shall stand in an `unsafe` context.

RATIONALE: On a processor without the features of the callee, the call executes an illegal instruction.

PORT-40 Operator syntax, a constructor, a destructor, a copy and a move are calls with no place for `unsafe`. Such a call is an error where PORT-39 requires an `unsafe` context.

PORT-41 A function with `@target` that is taken as a value drops its features, and taking it requires `unsafe`.

PORT-42 Code without the features of an imported function that the backend always inlines cannot call that function.

PORT-43 On WebAssembly, every feature that an attribute names shall already be in the level of the build.

RATIONALE: A WebAssembly module with an instruction that the engine lacks does not load.

PORT-44 The compiler decides `defined!` for each file from the level of the file. `@target` does not change the result, and `@set_file_target` does.

PORT-45 A file that imports a file with `@set_file_target` sees the features of that file. A call into it from a file without the features shall stand in an `unsafe` context.

PORT-46 A file with `@set_file_target` reads its imported headers at its own level. A header can therefore declare a global name there that the level of the compile line does not have.

A name behind a feature macro is an example.

PORT-47 Every other file reads the headers at the level of the compile line. It cannot build a body that names such a header name.

PORT-48 An `inline` function of a file with `@set_file_target` whose body names such a header name is built once. The copy stands in the object of that file, at the level of that file, and other files call it.

PORT-49 These bodies are `SC473E` when they name such a header name, because each file that uses them builds them again:

a. A generic body.

b. The body of an `inline` function that passes a lane vector by value, where the level decides the form.


In item b, the level of the compile line passes the vector in another form than the level of the file.

PORT-50 Taking the address of a header function that only the level of the file declares is `SC471E`.

PORT-51 A lane vector of 256 bits or 512 bits passes by value only where both sides use the same register form.

PORT-52 Between two functions of one file, the features of both shall agree for PORT-51.

PORT-53 A function that other files, `@export` or C can call takes or returns such a vector by value under one condition. The level of its file has the feature for the width. An `inline` function and a generic function are exceptions.

On x86-64, that feature is `avx` for 256 bits and `avx512f` for 512 bits.

PORT-54 A function value whose type passes such a vector by value follows PORT-53.

PORT-55 A lane vector passed by value is an error where the compile disables the vector registers, as `--kernel-mode` does on x86-64.

PORT-56 On x86-64 macOS and on s390x, the alignment of a wide vector follows the level of the file. Files at different levels do not share a type that holds one.

PORT-57 The compiler reports a breach of PORT-51 to PORT-56 with the codes that table 6 lists in 3.1.7.

TABLE 6. Codes for a lane vector that crosses a level

| Situation | Code |
|---|---|
| a function value whose type passes the vector at another level | `SC435E` |
| a call, an outside function or an imported function that does so | `SC436E` |
| a target with no vector registers for the vector | `SC437E` |
| a shared type whose alignment depends on the level | `SC438E` |

#### 3.1.8 Compiler hosts

PORT-58 The compiler itself is built for these hosts: Linux with musl, Windows with MinGW, FreeBSD, NetBSD and macOS.

PORT-59 The binaries of the compiler have these lowest processors: `x86-64-v2`, `pentium4` for 32-bit x86, `armv8-a`, `rv64gc` and `apple-m1`.

PORT-60 The binaries of the toolchain are not built for the processor of the machine that builds them.

KS-BLD-0002 1.0-w01 3.1.7 specifies the targets of a build of the compiler.

### 3.2 Standards compliance

#### 3.2.1 Object formats, calling conventions and ABIs

PORT-61 Kairo uses the C++ ABI of the target, Itanium or MSVC.

PORT-62 The object formats, the calling conventions, the C++ ABIs and the debug format of `--dwarf-version` are those of clang and LLVM for the target triple.

KS-TLC-0001 1.0-w01 3.1 specifies the model of code generation. The language reference states the rules that bind a Kairo declaration to the C and C++ ABI, which are language rules. KS-ERR-0001 1.0-w01 specifies the propagation of exceptions across the boundary.

#### 3.2.2 C++ dialect

PORT-63 The compiler compiles C++ in the dialect that `--cxx-std` names. The default is `c++23`.

PORT-64 The flag `--cxx-std` accepts `c++20`, `c++23`, `c++26` and the `gnu++` spelling of each.

PORT-65 The compiler compiles a C input with the default C standard of clang, unless `--c-std` is given.

#### 3.2.3 C++ ABI of a target

PORT-66 The C++ ABI follows the triple. It is the MSVC ABI on `*-windows-msvc` and the Itanium ABI everywhere else.

#### 3.2.4 Floating point

PORT-67 The builtin float types have the formats that table 7 lists in 3.2.4.

TABLE 7. Formats of the float types

| Types | Format |
|---|---|
| `f16`, `f32`, `f64`, `f128`, `f256`, `f512` | IEEE 754 |
| `f80` | x87 extended |
| `bf16` | bfloat16 |
| `f8e4m3`, `f8e5m2` | the 8-bit formats of the OCP |

The language reference defines the semantics of these types, on its page about primitives.

PORT-68 The flags of table 8 in 3.2.4 change how the compiler treats floating point.

TABLE 8. Flags for floating point

| Flag | Default | Effect |
|---|---|---|
| `--fp-model` | `precise` | PORT-69 states `strict` and `fast` |
| `--fp-contract` | PORT-70 states it | contracts as `off`, `on` or `fast` |
| `--fast-math` | off | selects the fast-math set |

PORT-69 The value `strict` of `--fp-model` allows no contraction and honors the rounding mode and the exception behavior. The value `fast` selects the fast-math set.

PORT-70 The default of `--fp-contract` is `on` where the target has a fused multiply-add for `f32` or `f64`, and `off` elsewhere.

PORT-71 Under `on`, as the default or written, a multiply and an add can fuse only where the features of the function have a fused multiply-add. The two operations stand within one expression, and never fuse across statements.

PORT-72 A given `--fp-contract` wins over `--fp-model`.

PORT-73 The value `off` rounds every evaluation alike.

RATIONALE: Without the instruction, a fused operation that is folded at compile time rounds differently from a multiply and an add at run time. The default is `off` there, so that one program does not hold both results.

PORT-74 The decision between `on` and `off` reads the processor and the features of the compile. `--march`, `--mcpu`, `--mfeatures` and the host processor default (see 3.1.6) all count.

PORT-75 Kairo code can fuse on the architectures that table 9 lists in 3.2.4, under the condition of the table.

TABLE 9. Architectures that fuse a multiply and an add

| Architecture | Fuses when the processor has |
|---|---|
| x86, x86-64 | `fma` or `fma4` |
| AArch64 | floating point, which it always has unless it is turned off |
| 32-bit Arm | VFPv4 and the conditions of PORT-77 |
| RISC-V | `f` or `zfinx` |
| LoongArch | `f` |
| PowerPC | hard float without `spe` |
| SystemZ | no soft float |
| any other, such as WebAssembly and `mips` | never |

PORT-76 The levels `x86-64-v3` and higher have `fma`. Baseline x86-64 and i686 do not.

PORT-77 A 32-bit Arm target fuses when all of these hold:

a. The processor has VFPv4.

b. The operating system is not Darwin.

c. The compile uses no soft float.

d. The fused operations of the processor are not slow.

e. For `f64`, the processor has double-precision floating point.


PORT-78 The flag `-fsoft-float` turns contraction off on every architecture.

PORT-79 The compiler decides contraction for each function and each type.

PORT-80 A function with `@target`, or in a file with `@set_file_target`, decides by its own features. Under the default, it fuses a multiply and an add of a type exactly where those features have a fused multiply-add for the type. This holds also in a build whose level has none.

PORT-81 A lane vector of floats follows the rule of its lane type.

PORT-82 The compiler folds a product and a sum unfused when both are constants after inlining. A function that fuses at run time can therefore differ from its folded form by one rounding.

PORT-83 Kairo code and the C++ headers that it imports have different defaults for floating point. The code of a header keeps the defaults that C++ has on the target, or what the floating-point flags of the command line say.

PORT-84 A template of a header keeps the defaults of the header also in an instance for a use in Kairo. The same expression written in Kairo keeps the defaults of Kairo.

PORT-85 The compiler compiles C and C++ input files with the floating-point defaults of clang and the floating-point flags of the command line.

#### 3.2.5 Debug information

PORT-86 The flag `-g` emits debug information in the version that `--dwarf-version` names. The accepted versions are 2 to 5, and the default is 5.

PORT-87 On `*-windows-msvc`, the flag `-g` emits CodeView.

#### 3.2.6 Reproducible output

PORT-88 The flags of table 10 in 3.2.6 control the dates and the paths in the output of a build.

TABLE 10. Flags for reproducible output

| Flag | Effect |
|---|---|
| `--source-date-epoch=<n>` | sets the date and time of the C and C++ macros |
| `--no-timestamps` | the same as `--source-date-epoch=0` |
| `--remap-path-prefix=old=new` | rewrites the prefix in the places of PORT-89 |
| `--debug-prefix-map`, `--coverage-prefix-map` | the narrower maps |

The macros of the first row are the date and time macros of C and C++.

PORT-89 The flag `--remap-path-prefix` rewrites the prefix in each of these:

a. Debug information.

b. Coverage mappings.

c. The file-name macros.

d. The file names that a program carries: panic locations, crash messages and `file!`.


PORT-90 An object is LLVM bitcode in these two cases, and native in every other case:

a. The build links with link-time optimization, on a target of LINK-42 (see KS-TLC-0006 1.0-w01 3.2.6).

b. The flag `--lto` is given with `-c`.


In item a, the flag `-O3`, `-O4` or `--lto` selects link-time optimization. KS-TLC-0006 1.0-w01 3.2.6 specifies link-time optimization.

#### 3.2.7 Source text

PORT-91 Source files are UTF-8.

KS-LEX-0001 1.0-w01 3.1 specifies source files.

#### 3.2.8 Not targeted

PORT-92 Kairo does not implement or check conformance to ISO C, ISO C++ or the Portable Operating System Interface. The same holds for coding standards, such as those of the Motor Industry Software Reliability Association and the Software Engineering Institute.

C and C++ code reaches Kairo through its interop, which KS-FFI-0001 1.0-w01 specifies. A program calls the Portable Operating System Interface as it calls any other C interface.
