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

## Standards compliance

Kairo uses the target's C++ ABI, Itanium or MSVC. Object formats, calling conventions, the C++ ABIs and DWARF are those that clang and LLVM implement for the target triple ([Codegen.md](Codegen.md#model)). The rules that bind a Kairo declaration to the C and C++ ABI are language rules, in the language reference; the propagation of exceptions across the boundary is specified in [Panic.md](Panic.md).

### C++ ABI

The C++ ABI follows the triple: Itanium everywhere except on `*-windows-msvc`, which uses the MSVC ABI.

### Floating point

The binary floating-point types other than `f80` are IEEE 754 formats; their semantics are defined by the language reference (primitives).

### Source text

Source files are UTF-8 ([Lexing.md](Lexing.md#source-files)).

### Not targeted

Kairo does not implement or check conformance to ISO C, ISO C++, POSIX, or coding standards such as MISRA and CERT. C and C++ code reaches Kairo through its interop ([Interop.md](Interop.md)), and POSIX APIs are called as any other C API is.
