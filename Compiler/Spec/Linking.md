# Linking

Document identifier: KS-TLC-0006  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: LINK  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What the compiler decides about a link

Kairo links with lld, which is part of the compiler. The compiler itself decides the library directories, the start-up objects of the C runtime, the runtime libraries and the order of the arguments. It never runs a system linker.

KS-TLC-0002 1.0-w01 3.1.5 specifies when a run links, what `-o` names and where objects go.

The object formats are the Executable and Linkable Format, the Portable Executable and the Common Object File Format, among others.

## 3 Requirements

### 3.1 Linker structure

LINK-1 The compiler fixes the linker line before the linker runs.

LINK-2 The flag `-v` prints the linker line as `L005V`.

LINK-3 The flag `--print-ld-args` prints the linker line and does not link.

LINK-4 The flag `--print-dirs` prints the directories that the compiler resolved for the target.

LINK-5 The messages of the linker are reported as `L002`, at the severity of each message. The verbose and debug messages print only under `-v`.

LINK-6 The link runs inside the compiler, except in the cases of LINK-7.

LINK-7 The link runs in a separate process in each of these cases:

a. A linker option requires it, as `-mllvm` and a plugin option of that kind do. The process is `kld`.

b. The linker failed fatally inside the compiler, which holds for every later link. The process is `kld`.

c. The target is `wasm32-wasip2`. The process is `wasm-component-ld`.


LINK-8 A link that needs `kld` and does not find it beside the compiler is a fatal error.

### 3.2 Link jobs

#### 3.2.1 Objects and libraries of a link

LINK-9 A batch has one link.

LINK-10 The link holds these items, in this order:

a. The objects of each Kairo file.

b. The objects of the C and C++ inputs.

c. The link inputs of the command line.

d. The objects of the Kairo library, when it is linked (see KS-TLC-0002 1.0-w01 3.1.6).


LINK-11 The objects of the Kairo library are lazy members, which the link takes only when something needs them.

LINK-131 A link takes one copy of each runtime file. Where the run compiles the runtime for its own objects and a cached Kairo library holds it too, the copy that the run compiled takes the place of the copy of the library.

LINK-12 An object that two inputs share is linked once.

LINK-13 The list holds what the run emitted and never the contents of a directory.

A `--cache-dir` that is used again can hold objects of modules that are gone.

LINK-14 On a MinGW target, the compiler adds `-l winpthread` when a Kairo file imports `pthread.h` and the command line names neither `winpthread` nor `pthread`.

#### 3.2.2 Stack of the main thread

LINK-15 The link reserves the stack of the main thread.

LINK-16 On a target with an operating system the reservation is 8 MiB on the Executable and Linkable Format and the Portable Executable, and 1 MiB on wasm32. Every executable and every shared library on such a target gets it.

LINK-17 Mach-O gets no reservation unless `--stack-size` names one, because the start-up code raises the soft limit to the same size instead.

LINK-18 A target with no operating system takes the stack of its image.

LINK-19 The flag `--stack-size=<bytes>`, with an optional suffix `K` or `M`, replaces the size.

LINK-20 The flag `--stack-size=0` leaves the choice to the linker.

LINK-21 On wasm32 the flag `--wasm-stack-size` has precedence over `--stack-size`.

#### 3.2.3 Host libraries that need a newer glibc

LINK-22 For each shared library of the host that needs a newer glibc symbol version, the compiler gives one warning when all of these hold:

a. The link succeeded.

b. The link is in the floor mode (see KS-TLC-0002 1.0-w01 3.3.5).

c. The manifest of the sysroot names its glibc.


LINK-23 The warning names the glibc that the program needs at run time.

#### 3.2.4 Identical code folding and unreferenced sections

LINK-24 An optimized build, at `-O1` or higher, links with safe identical code folding by default, except on WebAssembly targets.

LINK-25 On targets of the Executable and Linkable Format and the Common Object File Format, the objects record which addresses are significant. On these targets, only functions whose address is not significant are folded.

LINK-26 The flag `--no-icf` turns the folding off. At `-O0` the folding is off by default.

LINK-27 An optimized build also drops unreferenced sections.

LINK-28 The flag `-fgc-sections` is on by default at `-O1`, `-O2`, `-O3`, `-Os` and `-Oz`, and off at `-O0` and `-Og`. In a link of LINK-129 it is on at every level.

LINK-29 The flag `-fno-gc-sections` turns the drop of unreferenced sections off.

LINK-30 The linker receives `--gc-sections` on the Executable and Linkable Format, MinGW and WebAssembly, `-dead_strip` on Mach-O and `-opt:ref` on the Common Object File Format.

LINK-31 While `-fgc-sections` is on, a Kairo file is compiled with a section for each function and each global.

A file in one section has nothing to drop.

LINK-32 The C and C++ inputs keep the section layout of clang.

LINK-33 A function or global that `@link_section` names keeps that section, whatever section the split gives it.

#### 3.2.5 Symbols of the global allocator

LINK-34 A program file that writes `@global_allocator(A)` defines the C symbols of the global allocator (see KS-FFI-0001).

LINK-35 The definitions of these symbols in the runtime are weak, so those of the program take precedence in the link.

LINK-36 A second file of the program that sets the global allocator is one `L002E` error at the link, "the global allocator is set twice".

This error appears when no earlier check caught the second file (see KS-TLC-0002 1.0-w01 3.1.3).

#### 3.2.6 Link-time optimization

LINK-37 The level `-O3` links with thin link-time optimization, and `-O4` links with full link-time optimization.

LINK-38 The flag `--lto` overrides the choice of the level.

LINK-39 Under link-time optimization every object that the build compiles is LLVM bitcode: the Kairo files, the runtime, and the C and C++ inputs.

LINK-40 The linker optimizes the bitcode at the level of the build.

LINK-41 A run that does not link writes native objects unless `--lto` is given.

LINK-42 Link-time optimization is built only for targets of the Executable and Linkable Format with an operating system and its C library.

Mach-O and MinGW run initializers in link order, which a link-time-optimized object does not keep. With no C library the memory functions are those of the os layer.

LINK-43 On every other target `-O3` and `-O4` link native objects, and an explicit `--lto` is `U035W`.

LINK-44 Link-time optimization keeps the priorities of initializers, so the order of 3.3 holds.

LINK-45 The level `-O4` also has these effects:

a. On the Executable and Linkable Format and on Mach-O, the linker runs at its own level `-O3`.

b. The output is stripped unless `-g` is given.

c. Whole-program devirtualization and `-fstrict-vtable-pointers` are on.

d. On the Executable and Linkable Format, `-fno-plt` is in use unless `-fplt` is given.

e. Compact relative relocations (`RELR`) are in use on the bundled musl and on glibc 2.36 or later.


LINK-46 Whole-program devirtualization is off in each of these cases:

a. One of the flags `--shared`, `--export-dynamic`, `--emit-headers` and `-fno-rtti` is given.

b. The link-time optimization is thin.

#### 3.2.7 Output shapes

LINK-47 The output of a link has the shape that table 1 lists in 3.2.7.

TABLE 1. Output shapes

| Format | Default | `--shared` | `--static` |
|---|---|---|---|
| Executable and Linkable Format | a position-independent executable on Linux | a shared library | a static executable |
| Mach-O | a dynamic executable | a dynamic library | rejected |
| MinGW | a dynamic executable | a DLL | `-l` libraries are linked statically, with the exceptions of LINK-50 |
| MSVC | an executable on the static C runtime | not specified | not specified |
| WebAssembly | on WASI, a command module by default | rejected | no effect |


LINK-48 On the Executable and Linkable Format, the flag `-fno-pie` gives a fixed executable, and `--static` with `-fpie` gives a static position-independent executable.

LINK-49 The install name of a Mach-O dynamic library is `@rpath/<file>` unless one is given.

Mach-O rejects `--static` because its system library exists only as a dynamic library.

LINK-50 Under `--static` on MinGW, the `dynamic:` libraries and the import libraries of the system stay dynamic.

LINK-51 A sysroot whose manifest says `static = true` makes every link of the Executable and Linkable Format static. It also makes `--shared` an error (see KS-BLD-0005 1.0-w01 3.5.2).

LINK-52 An executable of the Executable and Linkable Format that has no start code, no C library and no shared object links static, with no interpreter.

LINK-53 The rule for such an executable also holds for a `kcc` executable linked with `-nostdlib`, where clang links a dynamic one.

LINK-54 On MinGW the C++ standard library and the unwinder are linked statically into every image. The C runtime and the Win32 libraries stay dynamic.

LINK-55 On MSVC, a C runtime library that `-l` names replaces the default static set.

EXAMPLE: The flags `-l msvcrt -l vcruntime -l ucrt` select the dynamic C runtime.

LINK-56 On Mach-O, the compiler drops options that have meaning only for the Executable and Linkable Format, some with a warning.

LINK-57 On Mach-O, a linker script or a version script is an error.

LINK-58 A WebAssembly target with no operating system links freestanding objects only (see KS-TLC-0002 1.0-w01 3.1.2).

LINK-123 For such a target, Kairo code, or an object that carries Kairo code, is `P011E`.

Such a target has no C library, and therefore no C++ standard library and no Kairo runtime.

LINK-128 A dynamic glibc link, and a dynamic link for FreeBSD or NetBSD, binds its symbols when the image is loaded.

The words `-z lazy` select lazy binding. The loader of musl always binds at load.

LINK-59 The flag `-l` takes one of these optional qualifiers:

a. The form `-l static:foo`.

b. The form `-l dynamic:foo`, which on the Executable and Linkable Format is an error on a static link.

c. The form `-l weak:foo`, on Mach-O.


LINK-60 On the Executable and Linkable Format, a name after `-l` that contains `/` or ends in `.a`, `.o` or `.so` is passed as a path.

#### 3.2.8 Compatibility of objects

The compiler makes two checks on the Kairo objects of a link before the linker runs.

LINK-61 Objects that use a calling convention that LLVM does not keep stable across releases shall come from one major version of LLVM.

LINK-62 The compiler refuses a link of an object that sets the global allocator with an object compiled as if no file set it.

LINK-63 The error names the object to rebuild (see KS-TLC-0002 1.0-w01 3.1.3).

LINK-133 Kairo objects and libraries of an earlier release do not link with those of this release (`L008E`). The link compares only the files that it takes. `kld` run by hand makes the same check.

LINK-134 With an `@handler(oom)`, the link rejects Kairo code compiled without `__KAIRO_OOM_HANDLER_SET__` that can run into undefined code after a retry.

LINK-64 An object that carries no such record, such as a C or C++ object, is not compared.

The link also compares the ABI numbers of its shared libraries.

LINK-124 A shared library is compared by its ABI number when its Kairo code is mixed with the image's.

That is so when the image takes a Kairo function or variable from the library. It is also so when the image loads the library and both export the same one. The loader then binds the name to one definition.

LINK-125 A library whose ABI number differs is an `L008E` error.

The same error holds for a library of Kairo code with no number beside an object that has one, and for the reverse.

LINK-126 A library that exports only C functions is not compared.

LINK-135 DLLs are not compared.

LINK-132 A dynamic glibc or BSD link binds its symbols at load (`-z now`), and `-z lazy` turns this off. A program whose library lacks a symbol fails at start. A `@preserve_*` function keeps its registers on the first call into a shared library.

LINK-127 The comparison covers the Executable and Linkable Format and Mach-O, and not the Portable Executable.

The comparison does not reach these cases:

a. A library that only another shared library needs.

b. A library that a Mach-O library re-exports and that is not on the command line.

c. A library that the program loads at run time.

d. On the Executable and Linkable Format, a library that `--remap-inputs` puts in the place of another.

e. On the Executable and Linkable Format, a library linked with `-z nosectionheader`.

Case a holds also when the library is on the command line and the linker leaves it out of the image. It holds also for a weak reference of the program to a function of it.

A library linked with `-Bsymbolic` is refused although it keeps its own uses to itself. A version script that exports only its C functions is the repair.

#### 3.2.9 Program handlers in the inputs of a link

The link reads each relocatable object, bitcode file and archive member for an external definition of `kairo_crash_handler` or `kairo_signal_handler`. It builds the Kairo library and the runtime to call the handlers that it finds.

The place of the lazy objects of the runtime changes in a program with a handler or a global allocator. They go ahead of the first shared library that has a Kairo runtime. Archives and shared libraries keep the order of the command line.

### 3.3 Initialization order

LINK-65 The initializers of globals run before `main` in this order:

a. The initializers of the builtin, std and os libraries run before every initializer of the program, on every target.

b. Within one file, globals initialize in the order written.

c. Across files, the order is a depth-first walk of the import graph from the entry file.


LINK-66 In that walk a file initializes after the files that it imports, and the walk follows the imports of a file in the order written.

LINK-67 The walk skips an import that closes a cycle, so the entry file of a cycle initializes after the rest of the cycle.

LINK-68 The attribute `@init_priority(N)` on a file-scope variable takes the initializer of the global out of that order.

LINK-69 Initializers with a lower N run first, and a global without the attribute runs after every global that has one.

LINK-70 Among globals with the same N, the order of LINK-65 applies.

LINK-71 On Mach-O the same rules hold across objects as well as within one object.

LINK-72 The N of a program is 401 to 65534, and the N of a library is 102 to 399. An N outside the range is `SC395E`.

KS-TLC-0013 specifies the other placement rules of the attribute.

LINK-73 The arguments of the program are recorded before any initializer of a global runs, so the initializer of a global can read them.

LINK-74 On a hosted target this record is the first initializer of the link.

### 3.4 WASI preview 2

LINK-75 A `wasm32-wasip2` link produces a component.

LINK-76 The program `wasm-ld` links the core module, and `wasm-component-ld` wraps it.

LINK-77 The program `wasm-component-ld` receives the path of `wasm-ld` and, for a command, the type `wit/command.wit` of the sysroot.

LINK-78 The compiler looks for `wasm-component-ld` in these places, in this order:

a. The file that `$KAIRO_WASM_COMPONENT_LD` names, when it names a file.

b. The directory `bin/` of the toolchain.

c. The directories of `PATH`.


LINK-79 Without `wasm-component-ld` the link is an error that names the places searched.

LINK-80 A dry run (`--print-jobs`) prints the line also when `wasm-component-ld` is missing.

LINK-81 A release ships `wasm-component-ld` in `bin/`, and `wasm-ld` as an alias of `kld`.

### 3.5 Sysroots

#### 3.5.1 Target and sysroot of a link

The driver resolves the target and picks the sysroot (see KS-TLC-0002 1.0-w01 3.3.5).

LINK-82 The link finds everything for that target in the sysroot, from the file system and the environment.

LINK-83 The compiler reports what the link cannot find, and never guesses it.

LINK-84 Only objects of the Executable and Linkable Format, Mach-O, the Common Object File Format and WebAssembly link.

#### 3.5.2 Sysroot shapes

LINK-85 A sysroot has one of the shapes that table 2 lists in 3.5.2.

TABLE 2. Sysroot shapes

| Shape | When | Layout |
|---|---|---|
| manifest | `<sysroot>/SYSROOT.toml` exists | the manifest is the authority |
| root (Executable and Linkable Format) | `<sysroot>/usr/lib` or `<sysroot>/usr/lib64` exists, as in `/` or a chroot | searched as `<root>/usr`, then `<root>` |
| prefix (Executable and Linkable Format) | anything else, such as `--sysroot=/usr` | the directory is the prefix |
| software development kit (Mach-O) | an Apple target without a manifest | see LINK-87 and LINK-88 |
| MinGW | `<arch>-windows-gnu` without a manifest | see LINK-89 |
| MSVC | `<arch>-windows-msvc` without a manifest | see LINK-90 |
| WebAssembly | a WebAssembly target | a wasi-sdk layout |


KS-BLD-0005 specifies the manifest.

LINK-86 In a root sysroot, an x32 link takes its libraries from `libx32`, and not from `lib32` or `lib64`.

LINK-87 With no `--sysroot`, the shape of the software development kit takes the first of these that is present:

a. The directory of `SDKROOT`, when it names the platform of the target.

b. The directory of `DEVELOPER_DIR`.

c. The selected or installed developer tools.


LINK-88 For a macOS target, `--macos-sdk` has precedence over `--sysroot` and over the bundled sysroot.

LINK-89 The MinGW shape uses each of these directories that holds the MinGW start-up object or library:

a. The directory `<sysroot>/<arch>-w64-mingw32`.

b. The directory `<sysroot>/usr/<arch>-w64-mingw32`.

c. The directory `<sysroot>`.


For this reason `--sysroot=/` never brings in libraries of the host in the Executable and Linkable Format.

LINK-90 With no `--sysroot`, the MSVC shape uses the `LIB` variable. With one, it uses an xwin tree or a Visual Studio tree, at its newest version.

LINK-91 A link for emscripten is rejected.

LINK-92 A manifest whose `triple` names another target is an error.

LINK-93 A manifest none of whose `lib_dirs` exists is an error.

#### 3.5.3 Freestanding runtime

##### 3.5.3.1 Runtime of the os layer and start code

LINK-94 Under `--freestanding` the link takes the runtime of the own build of the target.

LINK-95 Under `--freestanding` the entry is the free-standing start code of the os layer where no C start-up code is linked.

LINK-96 The os runtime is linked as lazy members when all of these hold:

a. The build has no builtin library (`--no-builtins`).

b. The build keeps the os layer.

c. The target is the Unified Extensible Firmware Interface, or it is x86, aarch64 or riscv64 with no operating system.


Such a member joins the link only when the link uses a symbol that the member defines.

LINK-97 The os runtime of LINK-96 holds these parts:

a. The memory functions.

b. The fault entry.

c. The crash output.


The crash output goes to the firmware console on the Unified Extensible Firmware Interface. It goes to COM1 and port `0xE9` on x86, and to the serial port of the virt board.

LINK-98 The os runtime is the default handler of KS-TLC-0013 1.0-w01 3.1.41.

LINK-99 A `@handler(crash)`, `@handler(signal)` or `@handler(oom)` of the program replaces the default handler, and `--no-oslib` removes it.

LINK-100 The C library functions of the os layer are weak definitions, so a definition of one in the program takes precedence.

These functions are `memcpy`, `memmove`, `memset`, `memcmp`, `strlen`, `abort`, `atexit` and `__cxa_atexit`.

LINK-101 With no builtin library, the only helpers of the compiler runtime in the link are those of LINK-114.

LINK-102 The entry is the start code of the os layer. It does these steps in this order, as a loader and a C runtime do before `main` on an operating system:

a. With no operating system, install the fault vectors.

b. Give the main thread its thread-local storage, and point the thread register at that storage.

c. Run the static constructors.

d. Call `main`, or `efi_main` on the Unified Extensible Firmware Interface.

e. Send the status of `main` out in the way that the target has.


LINK-103 The start code sends the status out in one of these ways:

a. On x86 with no operating system, back to the start code of the image, which halts.

b. On the virt board, through the power-off of the board.

c. On the Unified Extensible Firmware Interface, back to the firmware.

d. On Linux, through the `exit_group` system call.


LINK-104 The start code of the os layer is the entry on each of these targets:

a. The architectures x86, aarch64 and riscv64 with no operating system.

b. The Unified Extensible Firmware Interface on x86.

c. Linux on x86_64, i686, aarch64, riscv64 and loongarch64, with `--no-crt`.


LINK-105 On the Unified Extensible Firmware Interface of aarch64, riscv64 and loongarch64, the entry is the start code of that interface, which does the same steps.

LINK-106 The link keeps another entry and links no start code in each of these cases:

a. An `--entry` names another symbol.

b. The flag `--no-oslib` is given.

c. The code is 16-bit code, without `--image=flat` and without the layout of LINK-129.


The 16-bit code reaches its statics with 16-bit addresses, and a boot sector has no room for the start code.

LINK-129 The link of a 16-bit x86 program with the builtin library takes the layout of `--image=flat` when the command line names no layout. Its output is an executable of the Executable and Linkable Format.

LINK-130 Each of these on the command line names a layout:

a. The flag `--image`.

b. A linker script.

c. A linker word that places a section or picks the format of the output.

d. The flag `--pkg-config`, whose words can be such words.

##### 3.5.3.2 Thread-local storage of the main thread

LINK-108 This rule holds on the Executable and Linkable Format, where the start code sets the thread register. The link names for the start code the bounds and the alignment of the thread-local template.

The template consists of `.tdata` and `.tbss`. An image has no program headers from which the start code can read the bounds at run time.

LINK-109 On such a target the link also reserves the block of the main thread in zero-initialized memory.

LINK-110 The block lies in the `.bss` of the image under `--image` and in a link of LINK-129, and after `.bss` otherwise.

LINK-111 The block holds the copy of the template and what the thread register points at, on every layout of the target.

LINK-112 On the Common Object File Format, the block is in the frame of the start code.

LINK-113 The scheduler of a build that links the whole runtime of the os layer reads the same bounds.

##### 3.5.3.3 Build with neither the builtin library nor the os layer

The flags `--no-builtins --no-oslib --no-syslib --no-stdlib` give a build with neither the builtin library nor the os layer.

LINK-114 In such a build the link holds no runtime, whichever library roots the command line names, except for these objects:

a. The object of the stack limit, when the code has a runtime-sized array.

b. The object of the failed checks, when the code has a runtime-sized array or an index check.

c. The compiler-rt helpers, under `-fsoft-float` on x86 and under `--kernel-mode` on x86_64.

d. The helpers of 16-bit floats, on 32-bit x86 with an operating system and without SSE2.


LINK-115 In such a build, a program on a machine with no operating system shall define a `@handler(crash)` (`SC392E`).

LINK-116 An x86_64 `--image=multiboot2` image links the 32-bit entry code of the os layer also in such a build, because its linker script names that code.

#### 3.5.4 Runtime choice

LINK-117 The runtime library and the unwind library of a link are those that table 3 lists in 3.5.4.

TABLE 3. Runtime choice

| Target | Runtime library | Unwind library |
|---|---|---|
| Executable and Linkable Format | see LINK-118 | see LINK-119 |
| MinGW | see LINK-118 | see LINK-119 |
| Apple | compiler-rt, linked when present | that of the system library |
| MSVC | the Visual C++ runtime | the structured exception handling of the platform |
| WebAssembly | compiler-rt | none, unless `--unwindlib` or the manifest names libunwind |


LINK-118 On the Executable and Linkable Format and MinGW, the runtime library is the first of these that applies:

a. The library that `--rtlib` names.

b. The library that the manifest names.

c. With `--native`, compiler-rt.

d. On glibc and MinGW, libgcc when an installation of the GNU Compiler Collection is found.

e. In every other case, compiler-rt.


LINK-119 On the Executable and Linkable Format and MinGW, the unwind library is the first of these that applies:

a. The library that `--unwindlib` names.

b. The library that the manifest names.

c. The library that matches the runtime library.


LINK-120 On MSVC, the link takes compiler-rt in addition when `--rtlib` or the manifest asks for it.

LINK-121 The deployment target on Apple platforms is the first of these that is present:

a. The version flag, `--macos-version-min`.

b. The variable `<PLATFORM>_DEPLOYMENT_TARGET`.

c. The version of the operating system in the triple.

d. The version of the software development kit.


LINK-122 This rule covers a link of the Executable and Linkable Format in the floor mode and in the native mode. The link searches the library directories of the host after those of the sysroot.

These directories are those of `LIBRARY_PATH` and the system directories. KS-TLC-0002 1.0-w01 3.3.5 specifies the two modes.
