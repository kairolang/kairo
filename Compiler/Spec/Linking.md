# Linking

Kairo links with lld, which is part of the compiler. The compiler decides the library directories, the C runtime start-up objects, the runtime libraries and the order of the arguments itself, and never runs a system linker. When a run links, what `-o` names and where objects go are specified in [Driver.md](Driver.md#outputs-and-the-object-directory).

## Linker structure

The linker line is fixed before the linker runs, so it can be shown first. `-v` prints it as L005V. `--print-ld-args` prints it and does not link. `--print-dirs` prints the directories that were resolved for the target.

The messages of the linker are reported as L002 at the severity of each message; the verbose and debug ones print only under `-v`.

The link runs inside the compiler. It runs in a separate process, through `kld`, when a linker option requires it (`-mllvm`, or a plugin option of that kind), and for every later link once the linker has failed fatally inside the compiler. A link that needs `kld` and does not find it beside the compiler is a fatal error.

## Link jobs

A batch has one link. It holds, in this order:

1. the objects of each Kairo file;
2. the objects of the C and C++ inputs;
3. the link inputs of the command line;
4. the objects of the Kairo library, when it is linked ([Driver.md](Driver.md#runtime-and-the-kairo-library)), as lazy members that are taken only when something needs them.

An object that two inputs share is linked once. The list is what the run emitted and never the contents of a directory: a `--cache-dir` that is used again can hold objects of modules that are gone.

On a MinGW target, `-l winpthread` is added when a Kairo file imported `pthread.h` and the user named neither `winpthread` nor `pthread`.

After a successful link in the floor mode ([Driver.md](Driver.md#sysroot-selection)), against a sysroot whose manifest names its glibc, one warning is given for each shared library of the host that needs a newer version of a glibc symbol, and it names the glibc that the program now needs to run.

An optimized build, `-O1` and above, links with safe identical code folding by default, except on WebAssembly targets. On ELF and COFF targets the objects record which addresses are significant, and only functions whose address is not are folded. `--no-icf` turns it off. At `-O0` it is off by default.

An optimized build also drops unreferenced sections: `-fgc-sections` is on by default at `-O1`, `-O2`, `-O3`, `-Os` and `-Oz` and off at `-O0` and `-Og`, and `-fno-gc-sections` turns it off. It is `--gc-sections` on ELF, MinGW and WebAssembly, `-dead_strip` on Mach-O and `-opt:ref` on COFF. While it is on, a Kairo file is compiled with a section per function and per global, because a file in one section has nothing to drop; C and C++ inputs keep clang's layout.

A program file that writes `@set_global_allocator(A)` defines the C symbols of the global allocator ([Interop.md](Interop.md)). The runtime's own definitions of them are weak, so the program's win the link. A second file of the program that sets the global allocator, when no earlier check caught it ([Driver.md](Driver.md#batch-execution)), is reported at the link as one L002E error, "the global allocator is set twice".

### Output shapes

| Format | Default | `--shared` | `--static` |
|---|---|---|---|
| ELF | a position-independent executable on Linux; `-fno-pie` gives a fixed one | a shared library | a static executable; with `-fpie`, a static position-independent one |
| Mach-O | a dynamic executable | a dynamic library, with the install name `@rpath/<file>` unless one is given | rejected: the system library exists only as a dynamic library |
| MinGW | a dynamic executable | a DLL | `-l` libraries are linked statically, except `dynamic:` ones and the import libraries of the system |
| MSVC | an executable on the static C runtime | | |
| WebAssembly | on WASI, a command module by default | rejected | no effect |

A sysroot whose manifest says `static = true` makes every ELF link static and `--shared` an error ([SysRoot.md](SysRoot.md#sysroottoml)).

Further rules by format:

- On MinGW the C++ standard library and the unwinder are linked statically into every image. The C runtime and the Win32 libraries stay dynamic.
- On MSVC, naming a C runtime library with `-l` replaces the default static set; `-l msvcrt -l vcruntime -l ucrt` selects the dynamic C runtime.
- On Mach-O, options that have meaning only for ELF are dropped, some with a warning; a linker script or a version script is an error.
- A WebAssembly target with no operating system has no C library, so no C++ standard library and no Kairo runtime: it links freestanding objects only ([Driver.md](Driver.md#a-run)).

`-l` takes an optional qualifier: `-l static:foo`, `-l dynamic:foo` (on ELF, an error on a static link) and, on Mach-O, `-l weak:foo`. On ELF, a name that contains `/` or ends in `.a`, `.o` or `.so` is passed as a path.

### Compatibility of objects

Two checks are made on the Kairo objects of a link before the linker runs:

- Objects that use a calling convention that LLVM does not keep stable across releases must come from one major version of LLVM.
- An object that was compiled as if no file set the global allocator cannot be linked with an object that sets it. The link is refused and names the object to rebuild ([Driver.md](Driver.md#batch-execution)).

An object that carries no such record, such as a C or C++ object, is not compared.

## Sysroots

The driver resolves the target and picks the sysroot ([Driver.md](Driver.md#sysroot-selection)). The link then finds everything for that target in the sysroot, from the file system and the environment. What it cannot find is reported and never guessed. Only ELF, Mach-O, COFF and WebAssembly objects link.

### Sysroot shapes

| Shape | When | Layout |
|---|---|---|
| manifest | `<sysroot>/SYSROOT.toml` exists | the manifest is the authority ([SysRoot.md](SysRoot.md)) |
| root (ELF) | `<sysroot>/usr/lib` or `<sysroot>/usr/lib64` exists, as in `/` or a chroot | searched as `<root>/usr`, then `<root>` |
| prefix (ELF) | anything else, such as `--sysroot=/usr` | the directory is the prefix |
| SDK (Mach-O) | an Apple target without a manifest | with no `--sysroot`: `SDKROOT` when it names the platform of the target, then `DEVELOPER_DIR`, then the selected or installed developer tools. For a macOS target, `--macos-sdk` beats `--sysroot` and the bundled sysroot. |
| MinGW | `<arch>-windows-gnu` without a manifest | each of `<sysroot>/<arch>-w64-mingw32`, `<sysroot>/usr/<arch>-w64-mingw32` and `<sysroot>` that holds the MinGW start-up object or library, so `--sysroot=/` never pulls in ELF libraries of the host |
| MSVC | `<arch>-windows-msvc` without a manifest | with no `--sysroot`: the `LIB` variable; with one: an xwin tree or a Visual Studio tree, at its newest version |
| WebAssembly | a WebAssembly target | a wasi-sdk layout; WASI preview 2 and emscripten are rejected |

A manifest whose `triple` names another target, or none of whose `lib_dirs` exists, is an error.

### Runtime choice

| Target | Runtime library | Unwind library |
|---|---|---|
| ELF | `--rtlib`, then the manifest; with `--native`, compiler-rt; otherwise libgcc on glibc when a GCC installation is found, else compiler-rt | `--unwindlib`, then the manifest, else the one that matches the runtime library |
| Apple | compiler-rt, linked when present | the system library's |
| MSVC | the Visual C++ runtime, and compiler-rt in addition when `--rtlib` or the manifest asks for it | the platform's structured exception handling |
| WebAssembly | compiler-rt | none, unless `--unwindlib` or the manifest names libunwind |

The deployment target on Apple platforms is the version flag (`--macos-version-min`), then `<PLATFORM>_DEPLOYMENT_TARGET`, then the OS version of the triple, then the version of the SDK.

In the floor and native modes of [Driver.md](Driver.md#sysroot-selection), an ELF link searches the library dirs of the host (`LIBRARY_PATH` and the system dirs) after those of the sysroot.
