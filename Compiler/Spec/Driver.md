# Driver

The driver turns a command line into a batch: it parses the flags, finds the roots of the toolchain and the sysroot, runs each input through the pipeline or hands it to the C and C++ compiler, and links. The steps of the pipeline are specified in [Pipeline.md](Pipeline.md#compilation-phases), and the link in [Linking.md](Linking.md).

## Driver phases

### Entry points

| Binary | Role |
|---|---|
| `kairo` | the compiler driver |
| `kcc` | a driver that takes a clang command line ([Interop.md](Interop.md)) |
| `kld` | the linker, run as a separate process ([Linking.md](Linking.md)) |
| `ksys` | the sysroot generator ([SysRoot.md](SysRoot.md)) |
| `kfmt` | the formatter |
| `kals` | the language server ([LanguageServer.md](LanguageServer.md)) |

### A run

1. `--help`, `--help-hidden`, `--version` and `--explain <code>` print and exit.
2. The info queries print and exit without compiling, among them `--print-target-info`, `--print-dirs` and `--print-runtimes-revision`. `--print-target-info` needs no input.
3. A flag error is reported, and the run exits with status 1.
4. `--init` creates a project and exits, before any input is read ([Project templates](#project-templates)).
5. An `--input-encoding` other than UTF-8 is U009E. `--working-dir` changes the working directory before anything reads it, and is U010E if it cannot. A current directory that cannot be read (removed after the process entered it) is U001E, checked after `--working-dir` applies, so `--working-dir` rescues the run; `--init` runs after both.
6. The batch runs ([Batch execution](#batch-execution)).
7. The outputs of `--stats-file` and `--time-trace` are written. A path that cannot be written is U023E.

The exit status is 0 when the batch had no error; warnings alone exit 0. Otherwise it is 1, or the status of the sysroot generator: 2 for a refusal and 3 for a failed build ([Sysroot selection](#sysroot-selection)).

Three checks on the target are made before any input is read:

- A WebAssembly target with no operating system, such as `wasm32-unknown-unknown`, is P011E when Kairo code is compiled or linked, and its note names `--target=wasm32-wasi`: such a target has no C library, which the runtime needs. A build of C and C++ inputs alone is not refused.
- `--native` with `--target` is U016E.
- `--native` on a host that is not Linux is U017E.

### Batch execution

1. A run with no input is U004E.
2. Every input is classified and the plan of outputs is fixed before anything compiles ([Outputs and the object directory](#outputs-and-the-object-directory)). An input that cannot be used stops the run, and every such input is reported.
3. The `.k` files that C and C++ inputs include are found ([Interop.md](Interop.md)).
4. Whether the program sets the global allocator is settled: by `--global-allocator-set`, by a linked object whose file set it, or by a file that the inputs reach and that writes `@set_global_allocator(` at file scope.
5. Each Kairo input runs through the pipeline. An input runs even after an earlier one failed, and the errors of one input do not stop the checks of the next. After a fatal error, the C and C++ compiles, the runtime and the link do not run.
6. When the run links, a second script ([ScriptMode.md](ScriptMode.md#several-inputs)) or a second global allocator is an error.
7. With no errors, the C and C++ inputs are compiled, and the runtime when Kairo objects were emitted.
8. The link runs when the plan links and nothing failed. A link input in a run that does not link is L006W.

### Per-file stages

A Kairo input advances through these stages, and stops early for a flag:

| Stage | Stops here for |
|---|---|
| load: a file that cannot be read is I005F | |
| preprocess | `--preprocess` |
| parse | `--syntax-only` |
| Sema | `--type-check-only` |
| code generation | |

`--syntax-only` parses its inputs and none of their imports, and reads no C or C++ header, but still preprocesses the files they import, so that imported macros expand. When a C or C++ input includes a Kairo file, the Kairo inputs are analysed in full, because the include needs them.

### Outputs and the object directory

- `-o` names one output: the executable or library when the run links, and otherwise the single object, `.s`, `.ll`, `.bc` or `.pch`. `-o` that names a directory is I960F. In a run that does not link, more than one output with `-o` is I959F.
- The run links when it is not `-c` or `-S`, does not stop before code generation, has at least one Kairo, source or link input, and its `--emit` set links. `obj` alone links. One other kind does not, and `-o` names that file. Two or more kinds link only with `-o`, which then names the executable. Repeats and empty items do not count, so `obj,obj` is `obj`. An empty set, `--emit=`, is I961F. A build of headers alone writes their `.pch` files and stops. The default output of a link is `a.out`.
- Objects go to `--cache-dir` and are kept. Without it, a run that links uses a temporary directory that is removed after the link, or `<output>.kobj` under `--save-temps`; a run that does not link leaves the objects of the Kairo files its command line names, beside `-o` or in the working directory without `-o`; the objects of the library, the runtime and any other file are compiled into a temporary directory that the run removes, or kept in `<output>.kobj` under `--save-temps`. Either way the objects the run compiles are also kept in the object store, under `--cache-dir` when it is given and under the cache root otherwise, unless caches are off.
- With `--emit` kinds besides `obj` on a run that links, objects are still produced for the link. The listed kinds are outputs, written beside the executable when no `--cache-dir` is given.
- `--emit-scope=graph`, the default, compiles every Kairo file that the run reaches, and a run that links keeps them as above. `--emit-scope=inputs` writes them for the files of the command line only.
- In a run that reaches code generation, two C or C++ inputs with one stem, or two headers with one file name, are U013E. A Kairo input of the same stem writes `<stem>.k.<ext>` and does not clash.

### Runtime and the Kairo library

The runtime is the C and C++ sources in the `rt` directory beside the builtin library. The driver compiles them for the program and caches the objects under the cache root.

`--kairo-lib`, which `kcc` sets when it links, links builtin, std and the runtime from a library that the driver makes on first use, once per target and set of options, and kept under the cache root. Its objects are linked lazily, so a run's own copy of builtin wins ([Linking.md](Linking.md)).

The driver defines `__KAIRO_STACK_SIZE__`, the stack size in bytes that the program is built for, for Kairo files (`__KAIRO_STACK_SIZE__!`) and for the runtime's C sources. It is the size that [Linking.md](Linking.md) reserves, `--stack-size` included, and it is undefined where no size is fixed. The library for one stack size is not reused for another.

The cache root is `$KAIRO_CACHE_DIR`, else `$XDG_CACHE_HOME/kairo`, else `~/.cache/kairo`, else `%LOCALAPPDATA%/kairo`. With no root, nothing is cached. `$KAIRO_OBJECT_STORE` names the object store's directory on its own; `--cache-dir` takes precedence over it, and the library, runtime and link-time-optimisation caches stay under the root. The object store under the root is shared by every project of the user, and by `kairo` and `kcc` of one compiler build; another build never reads an object this one stored. A header of the program is keyed by its whole path there, and by its file name under `--cache-dir`, so a `--cache-dir` store may be moved with its project. A stored object ends in its length and a hash, and one that does not match is a miss. A hit refreshes an entry; an entry unused for 30 days is removed, and past 2 GiB the least recently used go first. A compile that expands `__DATE__`, `__TIME__` or `__TIMESTAMP__` is neither fetched from nor stored in the store, unless `-source-date-epoch` fixes them. `--no-cache`, or `KAIRO_NO_CACHE=1` in the environment of `kairo`, `kcc`, `kld` or `ksys`, acts as no root and also skips the `--cache-dir` object cache and the incremental records: nothing persistent is read or written.

### The heap behind malloc and operator new

`--heaplib=kairo|libc` (`-heaplib=` for `kcc`) picks the heap that serves C `malloc` and C++ `operator new`. Unset, it is `kairo` when the link holds Kairo code and `libc` otherwise. Any other value is U003E.

- A link that holds Kairo code links the runtime whole. Under `kairo`, the runtime's allocator replaces `malloc`, `free` and `operator new`. Under `libc`, Kairo's own allocations still come from the runtime's allocator, and `malloc` and `operator new` stay those of the C and C++ libraries.
- A link with no Kairo code links the runtime's heap alone under `kairo`, with no builtin, std or other runtime object, and nothing of Kairo's under `libc`.

The replacement happens only where the runtime's allocator can override: ELF and WebAssembly targets replace the C heap and `operator new`; MinGW replaces `operator new` and `delete` only; Apple, MSVC and NetBSD targets keep the system heap under either value.

## Flags

`kairo --help` lists the flags.

Accepted spellings are `--flag`, `--flag=value`, `--flag value`, short flags and clusters (`-abc`), joined short values (`-ofile`), and long flags with a single dash for the prefixes `W O f m X s D A E F g I L l Z` (`-Wall`, `-O2`, `-march=...`, `-DFOO=1`). `--` ends the options. `-` is the standard input. `-x <lang>` (`--language`) tags every following input until the next `-x`, and `-x none` restores classification by extension. A limit is spelled `--c<name>=<value>`, for example `--cmax-errors=50`.

Several letters have meanings of Kairo's own:

- `-I` is an import search dir and also a header search path ([Imports.md](Imports.md#search-dirs)).
- `-D` defines a Kairo macro and is not passed to C and C++ compiles; `--cxx-define` is.
- `--cxx-define` and `--cxx-undefine` apply in command-line order, as clang's `-D` and `-U` do: the last one for a name wins.
- `-E`, `-A`, `-F` and `-W <code>` are the diagnostic policy flags ([Diagnostics.md](Diagnostics.md#policy)). `--preprocess` is the spelling for preprocessing.

`--linker-arg` and `--ld-flags` are two spellings of one list, so their words reach the linker in the order of the command line.

`-f[no-]implicit-conv` and `-f[no-]cxx-implicit-conv` are specified in [ExprTyping.md](ExprTyping.md#c-implicit-conversions-at-a-crossing).

### Dialect flags and the library

A flag that changes a language rule, such as `-fno-implicit-conv`, `-fcxx-implicit-conv` or `-fno-strict-cxx-moves`, applies to the user's files only. The builtin and standard libraries compile in one fixed mode, whatever the user passes. `-fno-infer-purity` is the exception: it turns inference off in the libraries as well.

### Code-generating words

The words of the command line that change generated code (`-fPIE`, `-fpic`, `-fsanitize*`, `-fopenmp*`, `-fno-builtin*`, `-mmcu`, and `-ffreestanding`, which means `-fno-builtin`) apply to the Kairo files of the build as well as to C and C++ inputs ([Codegen.md](Codegen.md#model)).

### Optimization levels

`-O0` to `-O3`, `-Os`, `-Oz` and `-Og` are clang's levels; `-O` and `-Og` are `-O1`. `-O3` links with thin link-time optimization. `-O4` compiles as `-O3` and links with full link-time optimization, whole-program devirtualization and `--branch-to-branch` ([Linking.md](Linking.md#link-time-optimization)); it assumes that C++ inputs follow C++'s rules for reusing the storage of a polymorphic object. An explicit `--lto=off|thin|full` wins over the level. `kcc` keeps clang's levels: its `-O4` is `-O3`, and it builds no link-time optimization unless `-Xkairo --lto` asks.

### Flags with no effect

A flag that is accepted but has no effect is U005W, once per flag. `--help-hidden` lists those flags, marked `[not implemented]`, and the internal flags, marked `[internal]`. `--help` and `--help-hidden` print the flags under headings, the common flags first in each; `--help-hidden` adds the internal flags (compiler-development dumps and test switches) and the flags with no effect.

### Pipeline control

The action of a run is chosen by the highest of these flags that is given:

| Priority | Flag | The run |
|---|---|---|
| 1 | `--preprocess` | stops after preprocessing |
| 2 | `--syntax-only` | stops after parsing |
| 3 | `--type-check-only` | stops after Sema |
| 4 | `-c` | writes objects and does not link |
| 5 | `-S`, or `--emit=asm` alone | writes assembly |
| 6 | `--emit=llvm-ir` alone | writes LLVM IR |
| 7 | `--emit=llvm-bc` alone | writes LLVM bitcode |
| default | | compiles and links |

`--emit` takes a comma list of `obj`, `asm`, `llvm-ir` and `llvm-bc`; any other item is U003E. `-S` beside an explicit `--emit` adds `asm`, and alone it replaces `obj`. Each file writes `<module>.o`, `.s`, `.ll` or `.bc` under the object directory.

### Dumps

A dump flag does not change the action:

| Flag | Output | Point |
|---|---|---|
| `--print-macros` | the macros | after preprocessing |
| `--print-ast=tree\|flat\|canonical` | the syntax tree ([Parsing.md](Parsing.md#tree-dump)) | after parsing |
| `--print-unchecked-assumptions` | the C++ calls that are assumed not to move out of an argument ([Ownership.md](Ownership.md)) | after the checks |
| `--emit-headers=<dir>` | the interop headers ([Interop.md](Interop.md)) | after Sema, and only without errors |

### Parallelism

`--threads=N` sets the parallelism of a compile; 0, the default, is the number of logical CPUs, and `--cmax-threads` caps it. `--sema-threads=N` and `--codegen-threads=N` set the threads of Sema and of code generation; 0, the default, is `--threads`.

### Progress

`--progress=auto|always|never|lines` reports how far a run is, on the standard error.

| Value | Behaviour |
|---|---|
| `auto` (the default) | a status line when the standard error is a terminal and `TERM` is not `dumb`; nothing otherwise |
| `always` | the status line regardless of those checks |
| `never` | nothing |
| `lines` | one plain line per event |

The status line is erased before diagnostics print.

## Toolchain discovery

### Layout

An installed tree runs with no root flags. Everything is found relative to the toolchain prefix, the directory above the directory of the binary; a symlink on `PATH` still finds its tree.

| Root | Default | Flag or variable |
|---|---|---|
| resource directory of the C and C++ compiler | the highest version under `<prefix>/lib/clang/` | `--resource-dir` |
| builtin library | `<prefix>/lib/builtin` | `--builtins-dir` |
| standard library | `<prefix>/lib/std` | `--std-dir` |
| bundled sysroots | `<prefix>/sysroot/<triple>` | `--sysroot` |
| linker | `<prefix>/bin/kld` | |
| inputs of the sysroot generator | `<prefix>/share/kairo/sysroot` | `$KAIRO_SYSROOT_SHARE` |
| cache of the sysroot generator | `sysroot` under the cache root | `$KAIRO_SYSROOT_CACHE` |
| project templates | `<prefix>/share/kairo/templates/` | |

### Project templates

`kairo --init [dir]` creates a project in `dir`, the one input, or in the working directory when none is given. Two inputs are an error. The project is named by the base name of `dir`. A path whose base name is empty, or that exists and is not a directory, is refused. Where an identifier is needed, every byte of the name outside `[A-Za-z0-9_]` becomes `_`, and a leading digit gets a `_` before it: `my-app` is `my_app`, and `9.lives` is `_9_lives`.

`--init` never overwrites. Every destination is checked before the first write; if one exists, nothing is written, the first existing path is reported, and the exit status is 1. A missing template is an error as well. A write that fails removes every file already written and every directory that `--init` created, and exits with status 1, so a project is either complete or absent. When every file is written, each is printed as `created <path>`, followed by the template's closing lines.

### Root discovery

A root that no flag gives is discovered. A flag always wins. A given `--resource-dir` is also searched for `builtin/` and `std/`, before the layout. No builtin root is searched under `--no-builtins`; a root `--builtins-dir` names is still registered. No os, sys or std root is registered under `--no-oslib`, `--no-syslib` or `--no-stdlib`, with or without its directory flag. The libraries are layers, builtin, os, sys, std, each built on the ones before it. A flag that takes a layer out needs the flags of every layer after it, except that `--no-builtins` may keep os, which is written without the builtin library; a missing flag is U031E, which names the flags to add. On a target with an operating system other than UEFI, a run that links Kairo code with `--no-default-libs` or `--no-crt` while builtin is in the build is U032W, which names what the program supplies.

`--freestanding` takes no library out and implies none of `--no-builtins`, `--no-oslib`, `--no-syslib`, `--no-stdlib`, `--no-crt` or `--no-default-libs`. It means the program assumes no operating system: C and C++ inputs are compiled freestanding, C++ exceptions are off unless `-fexceptions` asks for them, no sysroot is required, and where no C startup is linked (a target with no operating system, UEFI, or `--no-crt`) the entry is the os layer's start code. The bare build is the explicit set `--no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs`.

Between the flag and the layout comes the library that an input lies in. A Kairo input whose nearest pinned `module.k`, walking up from its directory, says `module builtin` or `module kairo::std` makes that directory the builtin or std root, so a file of a checkout of the standard library is checked against that checkout and not against the installed copy ([Imports.md](Imports.md#the-std-and-builtin-roots)). Directories compare by real path. Inputs in two different copies of one library select nothing. When one library is selected in this way, the directory beside it whose `module.k` pins the other library becomes the root of that library. A flag for a library still wins for that library. The runtime's directory follows the builtin root.

A root that is still missing is P008W, and its note P008N names the flag to pass. `--help`, `--version` and the info queries do not print it.

### Sysroot selection

Without `--target`, the build compiles for the default target of the host ([Portability.md](Portability.md#targets)). An explicit `--target` is canonicalized once: a glibc version in the triple (`-glibc2.28`, or `.2.28`) is taken off and used only to look up the sysroot, and a macOS triple with no OS version gets a deployment floor of 11.0 on arm64 and 10.15 on x86_64. `-m32` and `-m64` rewrite the architecture of the triple.

The sysroot is chosen as follows:

- `--native`: the host is the sysroot, and the bundle for the host's C library still supplies the C++ standard library and the compiler runtime.
- `--target`, or no `--sysroot`: `<prefix>/sysroot/<triple>`, or the one directory there that names the same target in another spelling. A bundle that is not a directory, or has no valid `SYSROOT.toml`, is P007E.
- `--sysroot` without `--target`: that directory, as given.
- No bundle and no `--sysroot`: the cache of the sysroot generator, and then a build by the generator in the same process ([SysRoot.md](SysRoot.md)). A refusal is P009E and exit status 2, and `--no-sysroot-build` turns a missing root into that refusal. A build that fails is P010E and exit status 3. `--help`, `--version`, `--explain` and the info queries start no such build.

P008W is reported when no sysroot was found or the given one is not a directory, unless `--freestanding` asked for none or `--macos-sdk` stands in for one. A sysroot built by `ksys` is found under `--freestanding` as it is otherwise. For an Apple or MSVC target on a host of another operating system, the missing sysroot is P008E ([SysRoot.md](SysRoot.md#sdk-families)).

How far the host's own headers and libraries are used depends on the mode:

| Mode | When | Effect |
|---|---|---|
| floor | a Linux host, the same architecture, and no `--target`, `--sysroot` or `--freestanding` | the host's system include and library dirs are searched after the bundled sysroot, so a header or library that the sysroot lacks comes from the host, while the C library never does. `LIBRARY_PATH`, `NIX_CFLAGS_COMPILE` and `NIX_LDFLAGS` are read. A header that resolves through a host dir is P012W when a named include root is missing, or holds the first path component of the include but not the include. |
| native | `--native` | the host's C library, headers and libraries, with the bundled C++ standard library and compiler runtime |
| hermetic | anything else | no host dir and no search path from the host's environment: a cross build is the same on every machine |

`--pkg-config <name>` runs pkg-config and routes its words: `-I` and `-isystem` to `--ffi-include`, `-D` and `-U` to `--cxx-define` and `--cxx-undefine`, and `-L`, `-l`, `-pthread` and `-Wl,` to the link. In the floor and native modes, an `-I` or `-L` that names a system dir of the host is dropped. With `--target` it requires `PKG_CONFIG_SYSROOT_DIR` or `PKG_CONFIG_LIBDIR` (U018E). A query that fails is U019E.

## Native inputs

### Classification

An input that clang accepts is classified as clang classifies it, and `-x` takes clang's type names. Kairo adds `.k` and the link inputs.

| Class | Inputs | Handling |
|---|---|---|
| Kairo | `.k`, or `-x kairo` on a `.k` | the pipeline |
| source | C, C++, Objective-C, LLVM IR, preprocessed source, assembly (`.s`, `.S`) and the other sources clang compiles | compiled as a C or C++ input ([below](#c-and-c-inputs)) |
| header | `.h`, `.hh`, `.hpp` and the other header types | precompiled to `<file>.pch`; never linked |
| link input | `.o`, `.obj`, `.lib`, `.a`, `.so`, `.dylib`, `.dll`, `.tbd`, `.res` | the link |
| unsupported | a type that is not compiled, or `-x kairo` on a file that is not `.k` | U011E |
| unknown | no recognized extension and no `-x`; `-` without `-x` | U011E, which names `-x` |
| bad language | an `-x` that names no language | U011E |

An unknown extension is an error.

### C and C++ inputs

A C or C++ input is compiled by clang for the target of the build, against the sysroot of the build and at its optimization level, so that its objects match the Kairo objects of the same link. The words of `--cxx-flags` reach only these compiles. The language standard is that of [Portability.md](Portability.md#c-dialect). In a hermetic build, `CPATH`, `C_INCLUDE_PATH`, `CPLUS_INCLUDE_PATH` and `OBJC_INCLUDE_PATH` are not read. The errors of a C or C++ input are rendered as Kairo's are ([Diagnostics.md](Diagnostics.md#backend-diagnostics)), and one bad input does not fail the next. Kairo's linker is the only linker: no C or C++ compile links. In a `--shared` link on an ELF target, a C or C++ input is compiled position independent unless a PIC model was chosen (`-fpic`, `-fno-pic`, `--pic-level`, or a `--cxx-flags` word). The runtime a link carries compiles without the user's `--ffi-include`, `--cxx-define` and `--cxx-undefine`. `-nostdinc`, `-nostdlibinc` and `-nostdinc++` among the `--cxx-flags` words remove the standard roots as clang does: all of them, all but clang's builtin headers, or libc++. On a run that links, `-fuse-ld=lld` belongs to the link and does not reach the compiles.

### Actions and output naming

A C or C++ input follows the action of the batch: `-c` writes `.o`, `-S` writes `.s`, the `--emit` kinds write `.ll` and `.bc`, `--preprocess` preprocesses to the standard output or to `-o`, and `--syntax-only` and `--type-check-only` both check the syntax only. An input that has no such phase, such as LLVM IR under `--preprocess`, is skipped with U012W. An output is named `<object dir>/<stem>.<ext>`. The output of a header is `<file>.pch`, so `foo.h` writes `foo.h.pch`, kept in the working directory when the object directory is temporary.
