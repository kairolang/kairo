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

The link reserves the main thread's stack. A target with an OS gets 8 MiB on ELF and PE and 1 MiB on wasm32, in every executable and in every shared library; Mach-O gets no reservation unless `--stack-size` names one, since the start-up code raises the soft limit to the same size instead. A target with no OS takes the stack of its image. `--stack-size=<bytes>` (`K` and `M` suffixes) replaces the size, `--stack-size=0` leaves the choice to the linker, and `--wasm-stack-size` wins on wasm32.

On a MinGW target, `-l winpthread` is added when a Kairo file imported `pthread.h` and the user named neither `winpthread` nor `pthread`.

After a successful link in the floor mode ([Driver.md](Driver.md#sysroot-selection)), against a sysroot whose manifest names its glibc, one warning is given for each shared library of the host that needs a newer version of a glibc symbol, and it names the glibc that the program now needs to run.

An optimized build, `-O1` and above, links with safe identical code folding by default, except on WebAssembly targets. On ELF and COFF targets the objects record which addresses are significant, and only functions whose address is not are folded. `--no-icf` turns it off. At `-O0` it is off by default.

An optimized build also drops unreferenced sections: `-fgc-sections` is on by default at `-O1`, `-O2`, `-O3`, `-Os` and `-Oz` and off at `-O0` and `-Og`, and `-fno-gc-sections` turns it off. It is `--gc-sections` on ELF, MinGW and WebAssembly, `-dead_strip` on Mach-O and `-opt:ref` on COFF. While it is on, a Kairo file is compiled with a section per function and per global, because a file in one section has nothing to drop; C and C++ inputs keep clang's layout.

A program file that writes `@set_global_allocator(A)` defines the C symbols of the global allocator ([Interop.md](Interop.md)). The runtime's own definitions of them are weak, so the program's win the link. A second file of the program that sets the global allocator, when no earlier check caught it ([Driver.md](Driver.md#batch-execution)), is reported at the link as one L002E error, "the global allocator is set twice".

### Link-time optimization

`-O3` links with thin and `-O4` with full link-time optimization; `--lto` overrides the level. Every object the build compiles is then LLVM bitcode: the Kairo files, the runtime, and the C and C++ inputs. The linker optimizes them at the build's level. A run that does not link writes native objects unless `--lto` is given. It is built only for ELF targets with an operating system and its C library: Mach-O and MinGW run initializers in link order, which a link-time-optimized object does not keep, and with no C library the memory functions are the os layer's own. On every other target `-O3` and `-O4` link native objects, and an explicit `--lto` is U001W. Initializer priorities are kept, so [Initialization order](#initialization-order) holds.

`-O4` also links with the linker's own `-O3` on ELF and Mach-O, passes `--branch-to-branch` on ELF, strips the output unless `-g` is given, and turns on whole-program devirtualization and `-fstrict-vtable-pointers`. Whole-program devirtualization is off for `--shared`, `--export-dynamic`, `--emit-headers`, `-fno-rtti` and thin link-time optimization. On ELF `-O4` also uses `-fno-plt` unless `-fplt` is given, and RELR relative relocations on the bundled musl and on glibc 2.36 and later.

### Output shapes

| Format | Default | `--shared` | `--static` |
|---|---|---|---|
| ELF | a position-independent executable on Linux; `-fno-pie` gives a fixed one | a shared library | a static executable; with `-fpie`, a static position-independent one |
| Mach-O | a dynamic executable | a dynamic library, with the install name `@rpath/<file>` unless one is given | rejected: the system library exists only as a dynamic library |
| MinGW | a dynamic executable | a DLL | `-l` libraries are linked statically, except `dynamic:` ones and the import libraries of the system |
| MSVC | an executable on the static C runtime | | |
| WebAssembly | on WASI, a command module by default | rejected | no effect |

A sysroot whose manifest says `static = true` makes every ELF link static and `--shared` an error ([SysRoot.md](SysRoot.md#sysroottoml)).

An ELF executable that has no start code, no C library and no shared object links static, with no interpreter. This holds for a `kcc` executable linked with `-nostdlib` as well, where clang links a dynamic one.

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

## Initialization order

The initializers of globals run before `main` in this order:

1. The initializers of the libraries (builtin, std, os) run before every initializer of the program, on every target.
2. Within one file, globals initialize in the order written.
3. Across files, the order is a depth-first walk of the import graph from the entry file. A file initializes after the files it imports, and a file's imports are walked in the order written.
4. An import that closes a cycle is skipped during the walk, so the entry file of a cycle initializes after the rest of the cycle.

`@init_priority(N)` on a file-scope variable takes the global's initializer out of that order. Initializers with a lower N run first. A global without the attribute runs after every global that has one. Among globals with the same N, the order above applies. A program's N is from 401 to 65534; a library's is from 102 to 399. An N outside the range is SC395E. The rest of the attribute's placement rules are in [SemanticChecks.md](SemanticChecks.md).

The program's arguments are recorded before any global initializer runs, so a global's initializer may read them. On a hosted target the record is the first initializer of the link.

## WASI preview 2

A `wasm32-wasip2` link produces a component. The core module is linked with `wasm-ld` and wrapped by `wasm-component-ld`, which receives the `wasm-ld` path and, for a command, the sysroot's `wit/command.wit` type. The tool is found in this order: `$KAIRO_WASM_COMPONENT_LD` when it names a file, the toolchain's `bin/`, then `PATH`. Without one the link is an error naming the places searched; a dry run (`--print-jobs`) still prints the line. A release ships `wasm-component-ld` in `bin/`, and `wasm-ld` as an alias of `kld`.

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

### Freestanding runtime

Under `--freestanding` the link takes the runtime of the target's own build, with the os layer's free-standing start code as the entry where no C startup is linked. With no builtin library (`--no-builtins`) and the os layer kept, on UEFI and on x86, aarch64 and riscv64 with no operating system the os layer's runtime is linked as lazy members that join the link only when a symbol they define is used: the memory functions, the fault entry and the crash output (the firmware console on UEFI, COM1 and port `0xE9` on x86, the UART of the virt board). It is the default handler of [SemanticChecks.md](SemanticChecks.md#program-handlers): a `@crash_handler`, `@signal_handler` or `@oom_handler` of the program replaces it, and `--no-oslib` removes it. The os layer's C library functions (`memcpy`, `memmove`, `memset`, `memcmp`, `strlen`, `abort`, `atexit`, `__cxa_atexit`) are weak definitions, so a program's own definition of one takes precedence. With no builtin library the compiler runtime's helpers are not linked.

The entry is the os layer's start code, which does what a loader and a C runtime do before `main` on an operating system: with no operating system it installs the fault vectors; it gives the main thread its thread-local storage and points the thread register at it; it runs the static constructors; then it calls `main` (`efi_main` on UEFI) and sends its status out the way the target has: back to the image's start code with no operating system on x86, which halts; the power-off of the virt board; back to firmware on UEFI; the `exit_group` system call on Linux. The start code is the entry on x86, aarch64 and riscv64 with no operating system, on x86 UEFI, and on x86_64, i686, aarch64, riscv64 and loongarch64 Linux. aarch64, riscv64 and loongarch64 UEFI enter at the UEFI start code, which does the same. An `--entry` naming another symbol keeps that entry and links no start code, and so do `--no-oslib` and 16-bit code other than `--image=flat`, which reaches its statics with 16-bit addresses (a boot sector has no room for the start code either). On x86 Linux the thread register belongs to the operating system, which a program in user mode cannot set, so the start code sets none.

On ELF, where the start code sets the thread register, the link names the bounds and the alignment of the thread-local template (`.tdata` and `.tbss`) for it, since an image has no program headers to read them from at run time, and reserves the main thread's block in zero-initialized memory: in the image's `.bss` under `--image`, after `.bss` otherwise. The block holds the template's copy and what the thread register points at on every layout of the target. On COFF the block is in the start code's frame. The scheduler of a build that links the os layer's whole runtime reads the same bounds.

With neither the builtin library nor the os layer in the build (`--no-builtins --no-oslib --no-syslib --no-stdlib`), no runtime is compiled, whichever library roots the command line names, since nothing calls into one. A program on a machine with no operating system then defines a `@crash_handler` (SC392E). An x86_64 `--image=multiboot2` image still links the os layer's 32-bit entry code, which its linker script names.

### Runtime choice

| Target | Runtime library | Unwind library |
|---|---|---|
| ELF | `--rtlib`, then the manifest; with `--native`, compiler-rt; otherwise libgcc on glibc when a GCC installation is found, else compiler-rt | `--unwindlib`, then the manifest, else the one that matches the runtime library |
| Apple | compiler-rt, linked when present | the system library's |
| MSVC | the Visual C++ runtime, and compiler-rt in addition when `--rtlib` or the manifest asks for it | the platform's structured exception handling |
| WebAssembly | compiler-rt | none, unless `--unwindlib` or the manifest names libunwind |

The deployment target on Apple platforms is the version flag (`--macos-version-min`), then `<PLATFORM>_DEPLOYMENT_TARGET`, then the OS version of the triple, then the version of the SDK.

In the floor and native modes of [Driver.md](Driver.md#sysroot-selection), an ELF link searches the library dirs of the host (`LIBRARY_PATH` and the system dirs) after those of the sysroot.
