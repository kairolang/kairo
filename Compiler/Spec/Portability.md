# Portability

How the compiler chooses and describes a target, and which external standards it follows. Toolchain discovery is specified in [Driver.md](Driver.md#toolchain-discovery), sysroots in [Linking.md](Linking.md#sysroots) and [SysRoot.md](SysRoot.md), and building the compiler for each host in [BuildSystem.md](BuildSystem.md). What a type or a foreign signature means on a target is language semantics, defined by the language reference (primitives, the conversion lattice, the C and C++ ABI).

## Targets

### Effective triple

Every decision that depends on the target reads one triple, the effective triple:

1. `--target` if it is given, canonicalized as [Driver.md](Driver.md#sysroot-selection) specifies, else the default triple below.
2. `-m32` and `-m64` rewrite the architecture to its 32-bit or 64-bit variant, as `x86_64` to `i386`.
3. The result is normalized.

### Default triple

The default triple takes the architecture and the OS of the host, with a C library that the toolchain ships:

| Host | Default triple |
|---|---|
| Linux, with the glibc loader present | `<arch>-unknown-linux-gnu`, built against the glibc 2.31 sysroot, so the program runs on that glibc and on later ones |
| Linux, otherwise | `<arch>-unknown-linux-musl` |
| 32-bit Arm Linux | as above, with a hard-float environment (`gnueabihf`, `musleabihf`) |
| Windows | `<arch>-pc-windows-gnu`, and never `msvc` |
| anything else | the triple of the host, unchanged |

`--native` uses the same triple, with the libraries of the host in place of the bundled sysroot ([Driver.md](Driver.md#sysroot-selection)).

The vendor of the default Linux triple is always `unknown`, and never that of the host, which is `pc` on many distributions. The bundled sysroots and their compiler-runtime directories are named with `unknown`, the spelling that clang treats as canonical, so a link that another build system makes for Kairo's target finds them.

### `f80` and `long double`

`f80` is the `long double` of the target's C ABI, so it exists exactly where that type is the x87 extended format. This is a fact of the ABI and not of the hardware: `x86_64-windows-msvc` has x87 hardware and a binary64 `long double`. On any other target, `f80` is P003E at the spelling of the type, and the diagnostic names the Kairo type that equals the target's `long double` where there is one (`f64` for binary64, `f128` for binary128).

The compiler never substitutes another type for `f80`. The limits of `f80`, such as `f80::MAX`, are under the same rule.

### Codegen targets

The bundled LLVM has 16 backends and the experimental Xtensa one: X86, AArch64, ARM, RISC-V, WebAssembly, PowerPC, SystemZ, MIPS, LoongArch, SPARC, AVR, MSP430, BPF, NVPTX, AMDGPU and SPIR-V. A backend does not imply a sysroot: `ksys` builds one on first use for the targets that its inputs cover ([SysRoot.md](SysRoot.md)).

Target resolution reports, among others:

| Code | When |
|---|---|
| P003E | a primitive type does not exist on the target (`f80`) |
| P004F | the triple is unknown |
| P005F | the target machine cannot be constructed (reported by the info queries) |
| P006E | `--mcpu` names a CPU that the target does not have; `--mcpu native` with `--target`; `--mtune native` for a target whose architecture is not the host's; on x86, `--march` that names an unknown CPU |
| P007E | a bundled sysroot is malformed |
| P008W | a root or a sysroot is not found |

### Target CPU

The CPU of a compile is decided once and reaches every part of the build: Kairo code, C and C++ inputs, and the runtime's objects.

| Build | CPU |
|---|---|
| `--march` or `--mcpu` given | what the flag names. `--mcpu` is the CPU alone and wins over `--march` for the CPU. `--mcpu native` is the CPU of the host and is refused with `--target`. |
| `--target` given | the default CPU of the target (`x86-64` with generic tuning on x86-64) |
| neither, on an x86-64 host | the host CPU default: the highest x86-64 level that the host has (`x86-64-v2`, `-v3`, `-v4`, else `x86-64`), tuned for the CPU of the host unless `--mtune` names another |
| neither, on an AArch64 host | the host CPU default: the CPU of the host and its features |
| neither, on any other host; `-m32` or `-m64` that leaves the architecture of the host | the default CPU of the target |
| `--mcpu baseline` | the default CPU of the target, on the host as well: the same choice that a `--target` build gets |

- An x86-64 level counts only on top of the level below it, and only when the host has its whole feature set. The level is used, and not the exact model of the host, so the program runs on every CPU of that level.
- A `--target` build never follows the host, even when the triple is the host's own: the host says nothing about the machine that the program will run on. A program meant for other machines is built with `--mcpu baseline` or, on x86-64, with `--march=x86-64`.
- `--mtune native` tunes for the CPU of the host. Tuning changes no result, so a `--target` build for the architecture of the host takes it as well; for a target of another architecture it is P006E.
- `kcc` keeps the rule of clang on the host as well: the default CPU of the target unless `-march` or `-mcpu` is given.
- `--print-target-info` labels the CPU by its source: `CPU` for `--mcpu`, `Host CPU`, with `Tune CPU` under it where they differ, for the host default, and `Default CPU` for the target's own.

### Function target features

`@target("f1,f2")` builds one function with CPU features the build's level lacks, and `@set_file_target("f1,f2")` as the first item of a file does the same for every function of the file. The string names the backend's features for the target architecture. An element may be `arch=<level>`, a named ISA level that stands for its features: `x86-64`, `x86-64-v2`, `x86-64-v3`, `x86-64-v4` on x86; `armv8-a` to `armv9.7-a` on AArch64; the RISC-V profiles `rvi20u64`, `rva20u64`, `rva22u64`, `rva23u64`, `rvb23u64` and `rvi20u32`; `mvp` and `lime1` on WebAssembly; `la64v1.0`, `la64v1.1` on LoongArch; `arch8` to `arch15` on s390x. 32-bit ARM, PowerPC and MIPS have no levels. A feature or level the architecture does not have is SC144E; the attribute only adds features.

A function is built with the features of its file's level, its own `@target` features and what they imply. A call from a function that lacks features the callee has is allowed only in an `unsafe` context, since running the callee on a CPU without them is an illegal instruction; operator syntax, constructors, destructors, copies and moves are calls with no place for `unsafe` and are errors when they would need it. A `@target` function taken as a value drops its features and needs `unsafe`. An imported function that the backend always inlines cannot be called from code without its features. On WebAssembly every named feature must already be in the build's level, since a module with an instruction the engine lacks does not load.

`defined!` is decided per file, from the file's level: `@target` does not change it, and `@set_file_target` does. A file that imports one with `@set_file_target` sees its features, so a call into it from a file without them needs `unsafe`.

A file with `@set_file_target` reads its imported headers at its own level, so a header may declare a global name there that the compile line's level does not have (one behind a feature macro). Every other file reads the headers at the compile line's level and cannot build a body that names it. An `inline` function of the file whose body names one is built once, in the file's own object at the file's level, and other files call that copy. A generic body that names one, and an `inline` one whose signature passes a lane vector by value in a form the compile line's level passes differently, are built again by each file that uses them, so they are ill-formed (SC473E). The address of a header function only the file's level declares is not taken (SC471E).

A lane vector of 256 or 512 bits passes by value only where both sides use the same register form. Between two functions of one file the features of both must agree; a function that other files, `@export` or C can call, other than an `inline` or generic one, takes or returns one by value only when the file's level has the feature its width needs (`avx` or `avx512f` on x86-64); a function value of a type that passes one follows the same rule. Where the compile disables the vector registers (`--kernel-mode` on x86-64) a by-value vector is an error. On x86-64 macOS and s390x the alignment of a wide vector follows the file's level, so a type that holds one is not shared between files at different levels. Each case is SC001E.

### Compiler hosts

The compiler itself is built for Linux with musl, Windows with MinGW, FreeBSD, NetBSD and macOS, with conservative CPU floors: x86-64-v2, pentium4 for 32-bit x86, armv8-a, rv64gc and apple-m1 ([BuildSystem.md](BuildSystem.md#cross-targets)). The toolchain's own binaries are not built for the machine that builds them.

## Standards compliance

Kairo uses the target's C++ ABI, Itanium or MSVC. Object formats, calling conventions, the C++ ABIs and DWARF are those that clang and LLVM implement for the target triple ([Codegen.md](Codegen.md#model)). The rules that bind a Kairo declaration to the C and C++ ABI are language rules, in the language reference; the propagation of exceptions across the boundary is specified in [Panic.md](Panic.md).

### C++ dialect

C++ is compiled as `--cxx-std`, whose default is `c++23`. The accepted values are `c++20`, `c++23`, `c++26` and the `gnu++` spelling of each. A C input is compiled with clang's default C standard unless `--c-std` is given.

### C++ ABI

The C++ ABI follows the triple: Itanium everywhere except on `*-windows-msvc`, which uses the MSVC ABI.

### Floating point

The binary floating-point types other than `f80` are IEEE 754 formats; their semantics are defined by the language reference (primitives).

| Flag | Default | Effect |
|---|---|---|
| `--fp-model` | `precise` | `strict`: no contraction, rounding-mode and exception behaviour honoured. `fast`: the fast-math set. |
| `--fp-contract` | `on` where the target has a fused multiply-add, else `off` | `off`, `on` or `fast`; `on`, the default or written, fuses only where the function's features have a fused multiply-add; when given, it wins over `--fp-model` |
| `--fast-math` | off | the fast-math set |

Kairo's contraction is `on` where the target has a fused multiply-add for `f32` or `f64`, and `off` elsewhere. Under `on`, a multiply and an add within one expression may fuse, and never across statements. It is `off` without the instruction because a fused operation that is folded at compile time and the same operation computed at run time as a multiply and an add would round differently in one program; `off` rounds every evaluation alike. The decision reads the CPU and the features of the compile, so `--march`, `--mcpu`, `--mfeatures` and the host CPU default all count:

| Architecture | Fuses when the CPU has |
|---|---|
| x86, x86-64 | `fma` or `fma4` (x86-64-v3 and up; not baseline x86-64, not i686) |
| AArch64 | floating point (always, unless it is turned off) |
| 32-bit Arm | VFPv4, outside Darwin, with no soft float, on a CPU whose fused operations are not slow |
| RISC-V | `f` or `zfinx` |
| LoongArch | `f` |
| PowerPC | hard float without `spe` |
| SystemZ | no soft float |
| any other (WebAssembly, MIPS) | never |

`--soft-float` turns contraction off on every architecture.

The decision is made per function and per type. A function built with extra features (`@target`, or in a `@set_file_target` file) decides by its own features: under the default it fuses a multiply and an add of a type for which those features have a fused multiply-add, even in a build whose level has none, and it never fuses where its features have none. A float lane vector follows the rule of its lane type. A product and a sum that are both constants after inlining are folded unfused, so a function that fuses at run time can differ from its folded form by one rounding.

Kairo code and the C++ headers that it imports keep different floating-point defaults. The code of a header keeps the defaults that C++ has on the target, or what the user's floating-point flags say, also where one of its templates is instantiated for a use in Kairo; the same expression written in Kairo keeps Kairo's. C and C++ input files are compiled with clang's floating-point defaults and the user's flags.

### Debug information

`-g` emits DWARF of the version that `--dwarf-version` names (2 to 5; the default is 5). On `*-windows-msvc` it emits CodeView.

### Reproducible output

| Flag | Effect |
|---|---|
| `--source-date-epoch=<n>` | sets the date and time that the date and time macros of C and C++ report |
| `--no-timestamps` | the same as `--source-date-epoch=0` |
| `--remap-path-prefix=old=new` | rewrites the prefix in debug information, in coverage mappings, in the file-name macros and in the file names a program carries (panic locations, crash messages, `file!`) |
| `--debug-prefix-map`, `--coverage-prefix-map` | the narrower maps |

Objects are never LLVM bitcode.

### Source text

Source files are UTF-8 ([Lexing.md](Lexing.md#source-files)).

### Not targeted

Kairo does not implement or check conformance to ISO C, ISO C++, POSIX, or coding standards such as MISRA and CERT. C and C++ code reaches Kairo through its interop ([Interop.md](Interop.md)), and POSIX APIs are called as any other C API is.
