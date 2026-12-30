# Driver

Document identifier: KS-TLC-0002  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: DRIVER  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

The driver turns a command line into a batch. It parses the flags and finds the roots of the toolchain and the sysroot. It runs each input through the pipeline or hands it to the C and C++ compiler, and then it links. KS-TLC-0009 1.0-w01 3.2 specifies the steps of the pipeline, and KS-TLC-0006 specifies the link.

## 3 Requirements

### 3.1 Driver phases

#### 3.1.1 Entry points

DRIVER-1 The toolchain has the binaries that table 1 lists in 3.1.1.

TABLE 1. Entry points

| Binary | Role |
|---|---|
| `kairo` | the compiler driver |
| `kcc` | a driver that takes a clang command line (see KS-FFI-0001) |
| `kld` | the linker, run as a separate process (see KS-TLC-0006) |
| `ksys` | the sysroot generator (see KS-BLD-0005) |
| `kfmt` | the formatter |
| `kals` | the language server (see KS-TLC-0005) |

#### 3.1.2 A run

DRIVER-2 A run does these steps in this order:

a. `--help`, `--help-hidden`, `--version` and `--explain <code>` print and exit.

b. A flag error is reported, and the run exits with status 1.

c. The info queries print and exit without compiling.

d. The input encoding and the working directory are checked.

e. `--init` creates a project and exits, before any input is read (see 3.3.2).

f. The batch runs (see 3.1.3).

g. The outputs of `--stats-file` and `--time-trace` are written.


DRIVER-3 Among the info queries are `--print-target-info`, `--print-dirs` and `--print-runtimes-revision`. `--print-target-info` needs no input.

DRIVER-4 An `--input-encoding` other than UTF-8 is `U009E`.

DRIVER-5 `--working-dir` changes the working directory before anything reads it, and is `U010E` if it cannot.

DRIVER-6 A current directory that cannot be read is `U036E`, as when it was removed after the process entered it. The check comes after `--working-dir` applies, so `--working-dir` rescues the run.

DRIVER-7 `--init` runs after both `--working-dir` and the check of the current directory.

DRIVER-8 A path of `--stats-file` or `--time-trace` that cannot be written is `U023E`.

DRIVER-9 The exit status is one of these:

a. 0 when the batch had no error. Warnings alone exit 0.

b. 2 for a refusal of the sysroot generator, and 3 for a failed build of it (see 3.3.5).

c. 1 otherwise.


DRIVER-10 Three checks on the target are made before any input is read:

a. A WebAssembly target with no operating system, as DRIVER-11 states.

b. `--native` with `--target`, which is `U016E`.

c. `--native` on a host that is not Linux, which is `U017E`.


DRIVER-11 A WebAssembly target with no operating system, such as `wasm32-unknown-unknown`, is `P011E` when Kairo code is compiled or linked. Its note names `--target=wasm32-wasi`.

RATIONALE: Such a target has no C library, which the runtime needs.

DRIVER-12 A build of C and C++ inputs alone for such a target is not refused.

#### 3.1.3 Batch execution

DRIVER-13 A batch with no input is `U028E`.

DRIVER-14 A batch does these steps in this order:

a. Every input is classified, and the plan of outputs is fixed before anything compiles (see 3.1.5).

b. The `.k` files that C and C++ inputs include are found (see KS-FFI-0001).

c. The driver settles whether the program sets the global allocator, as DRIVER-16 states.

d. Each Kairo input runs through the pipeline.

e. With no errors, the C and C++ inputs are compiled, and the runtime when Kairo objects were emitted.

f. The link runs when the plan links and nothing failed.


DRIVER-15 An input that cannot be used stops the run, and every such input is reported.

DRIVER-16 The program sets the global allocator when one of these does:

a. The flag `--global-allocator-set`.

b. A linked object whose file set it.

c. A file that the inputs reach and that writes `@global_allocator(` at the top level.


DRIVER-17 An input runs even after an earlier one failed, and the errors of one input do not stop the checks of the next.

DRIVER-18 After a fatal error, the C and C++ compiles, the runtime and the link do not run.

DRIVER-19 When the run links, a second script (see KS-SYN-0005 1.0-w01 3.1.2) or a second global allocator is an error.

DRIVER-20 A link input in a run that does not link is `L006W`.

#### 3.1.4 Per-file stages

DRIVER-21 A Kairo input advances through the stages that table 2 lists in 3.1.4, and stops early for a flag.

TABLE 2. Per-file stages

| Stage | Stops here for |
|---|---|
| load | none |
| preprocess | `--preprocess` |
| parse | `--syntax-only` |
| Sema | `--type-check-only` |
| code generation | none |

DRIVER-22 A file that cannot be read is `I005F` at the load stage.

DRIVER-23 `--syntax-only` parses its inputs and none of their imports, and reads no C or C++ header.

DRIVER-24 `--syntax-only` still preprocesses the files that the inputs import, so that imported macros expand.

DRIVER-25 When a C or C++ input includes a Kairo file, the Kairo inputs are analyzed in full, because the include needs them.

#### 3.1.5 Outputs and the object directory

DRIVER-26 `-o` names one output: the executable or library when the run links, and otherwise the single object, `.s`, `.ll`, `.bc` or `.pch`.

DRIVER-27 `-o` that names a directory is `I960F`. In a run that does not link, more than one output with `-o` is `I959F`.

DRIVER-28 The run links when all of these hold:

a. It is not `-c` or `-S`.

b. It does not stop before code generation.

c. It has at least one Kairo, source or link input.

d. Its `--emit` set links.


DRIVER-29 The `--emit` set decides as follows:

a. `obj` alone links.

b. One other kind does not link, and `-o` names that file.

c. Two or more kinds link only with `-o`, which then names the executable.


DRIVER-30 Repeats and empty items in the set do not count, so `obj,obj` is `obj`. An empty set, `--emit=`, is `I961F`.

DRIVER-31 A build of headers alone writes their `.pch` files and stops.

DRIVER-32 The default output of a link is `a.out`.

DRIVER-33 Objects go to `--cache-dir` and are kept.

A run writes them in a directory of its own there and moves them to their places under the lock `.kairo-objects.lock`. It holds the lock until its link has ended.

DRIVER-34 Without `--cache-dir`, a run that links uses a temporary directory that is removed after the link. Under `--save-temps` it uses `<output>.kobj`.

DRIVER-35 Without `--cache-dir`, a run that does not link leaves the objects of the Kairo files that its command line names. They stand beside `-o`, or in the working directory without `-o`.

DRIVER-36 In such a run, the objects of the library, the runtime and any other file go to a temporary directory that the run removes. Under `--save-temps` they are kept in `<output>.kobj`.

DRIVER-37 Either way the objects that the run compiles are also kept in the object store, unless caches are off. The store is under `--cache-dir` when it is given. Otherwise the cache root holds it.

DRIVER-38 With `--emit` kinds besides `obj` on a run that links, objects are still produced for the link. The listed kinds are outputs, written beside the executable when no `--cache-dir` is given.

DRIVER-39 `--emit-scope=graph`, the default, compiles every Kairo file that the run reaches. A run that links keeps the objects as stated before in this clause.

DRIVER-40 `--emit-scope=inputs` writes objects for the files of the command line only.

DRIVER-41 In a run that reaches code generation, two C or C++ inputs with one stem, or two headers with one file name, are `U013E`.

DRIVER-42 A Kairo input of the same stem as a C or C++ input writes `<stem>.k.<ext>` and does not clash.

#### 3.1.6 Runtime and the Kairo library

The runtime is the C and C++ sources in the `rt` directory beside the builtin library.

DRIVER-43 The driver compiles the runtime for the program. The cache root holds the objects.

DRIVER-44 `--kairo-lib` links builtin, std and the runtime from a library that the driver makes on first use. There is one library for each target and set of options, and the cache root holds it.

DRIVER-45 `kcc` sets `--kairo-lib` when it links.

DRIVER-46 The objects of this library are linked lazily, so a run's own copy of builtin wins (see KS-TLC-0006).

DRIVER-47 The driver defines `__KAIRO_STACK_SIZE__`, the stack size in bytes that the program is built for. Kairo files read it as `__KAIRO_STACK_SIZE__!`, and the C sources of the runtime get it too.

DRIVER-48 The value is the size that the link reserves (see KS-TLC-0006), `--stack-size` included. The macro is undefined where no size is fixed.

DRIVER-49 The library for one stack size is not reused for another.

DRIVER-175 The library for one set of header and macro words of the command line is not reused for another. These words are the include directories, `-D`, `--force-include`, `--prelude` and the directories that `CPATH` and the variables of DRIVER-158 name, in their order.

#### 3.1.7 Cache root and object store

DRIVER-50 The cache root is the first of these whose environment variable is set, which is `HOME` for item c:

a. `$KAIRO_CACHE_DIR`.

b. `$XDG_CACHE_HOME/kairo`.

c. `~/.cache/kairo`.

d. `%LOCALAPPDATA%/kairo`.


DRIVER-51 With no root, nothing is cached.

DRIVER-52 `$KAIRO_OBJECT_STORE` names the directory of the object store on its own, and `--cache-dir` takes precedence over it. The library, runtime and link-time optimization caches stay under the root.

DRIVER-53 The object store under the root is shared by every project of the user, and by `kairo` and `kcc` of one compiler build. Another build never reads an object that this one stored.

DRIVER-54 A header of the program is keyed by its whole path in the store under the root, and by its file name under `--cache-dir`. A `--cache-dir` store may therefore be moved with its project.

DRIVER-55 A stored object ends in its length and a hash, and one that does not match is a miss.

DRIVER-56 A hit refreshes an entry. An entry unused for 30 days is removed, and past 2 GiB the least recently used go first.

DRIVER-57 A compile that expands `__DATE__`, `__TIME__` or `__TIMESTAMP__` is neither fetched from nor stored in the store, unless `-source-date-epoch` fixes them.

DRIVER-58 `--no-cache` acts as no root and also skips the `--cache-dir` object cache and the incremental records. Nothing persistent is read or written.

DRIVER-59 `KAIRO_NO_CACHE=1` in the environment of `kairo`, `kcc`, `kld` or `ksys` acts as DRIVER-58 states.

#### 3.1.8 The heap behind malloc and operator new

DRIVER-60 `--heaplib=kairo|libc` (`-heaplib=` for `kcc`) picks the heap that serves C `malloc` and C++ `operator new`. Any other value is `U003E`.

DRIVER-61 When it is unset, it is `kairo` when the link holds Kairo code and `libc` otherwise.

DRIVER-62 With `libc`, the two heaps are separate: `free` of C shall not get a block that Kairo code allocated.

DRIVER-63 A link that holds Kairo code links the runtime whole:

a. Under `kairo`, the allocator of the runtime replaces `malloc`, `free` and `operator new`.

b. Under `libc`, the allocations of Kairo code still come from the allocator of the runtime.

c. Under `libc`, `malloc` and `operator new` stay those of the C and C++ libraries.


DRIVER-64 A link with no Kairo code links the heap of the runtime alone under `kairo`, with no builtin, std or other runtime object. Under `libc` it links nothing of Kairo.

DRIVER-65 The replacement happens only where the allocator of the runtime can override:

a. Targets of the Executable and Linkable Format, and WebAssembly targets, replace the C heap and `operator new`.

b. MinGW replaces `operator new` and `delete` only.

c. Apple, MSVC and NetBSD targets keep the system heap under either value.

### 3.2 Flags

#### 3.2.1 Listing and spellings of the flags

DRIVER-66 `kairo --help` lists the flags.

DRIVER-67 The driver accepts these spellings:

a. `--flag`, `--flag=value` and `--flag value`.

b. Short flags and clusters (`-abc`), and joined short values (`-ofile`).

c. Long flags with a single dash for the prefixes `W O f m X s D A E F g I L l Z`.


EXAMPLE: `-Wall`, `-O2`, `-march=...` and `-DFOO=1` are long flags with a single dash.

DRIVER-68 `--` ends the options, and `-` is the standard input.

DRIVER-69 `-x <lang>` (`--language`) tags every following input until the next `-x`, and `-x none` restores classification by extension.

DRIVER-70 A limit is spelled `--c<name>=<value>`, for example `--cmax-errors=50`.

DRIVER-71 These letters have meanings of Kairo's own:

a. `-I` is an import search dir and also a header search path (see KS-SYN-0003 1.0-w01 3.3.2).

b. `-D` defines a Kairo macro and is not passed to C and C++ compiles, but `--cxx-define` is.

c. `-E`, `-A`, `-F` and `-W <code>` are the diagnostic policy flags (see KS-DIA-0001 1.0-w01 3.4.1).


DRIVER-72 `--cxx-define` and `--cxx-undefine` apply in command-line order, as `-D` and `-U` of clang do. The last one for a name wins.

DRIVER-73 `--preprocess` is the spelling for preprocessing.

DRIVER-74 `--linker-arg` and `--ld-flags` are two spellings of one list, so their words reach the linker in the order of the command line.

KS-TYP-0001 1.0-w01 3.2.5 specifies `-f[no-]implicit-conv` and `-f[no-]cxx-implicit-conv`.

#### 3.2.2 Dialect flags and the library

DRIVER-75 A flag that changes a language rule applies to the user's files only. Examples are `-fno-implicit-conv`, `-fcxx-implicit-conv` and `-fno-strict-cxx-moves`.

DRIVER-76 The builtin and standard libraries compile in one fixed mode, whatever the user passes.

DRIVER-77 The builtin, std, os and sys libraries infer purity in every build, also under `-fno-infer-purity`.

#### 3.2.3 Code-generating words

DRIVER-78 The words of the command line that change generated code apply to the Kairo files of the build (see KS-TLC-0001 1.0-w01 3.1). They apply to C and C++ inputs as well.

DRIVER-171 A warning flag of a `kcc` command, such as `-Wall` or `-Werror`, is about the C++ of the build. A `.k` file is compiled with the warnings of a command that gives no warning flag, and no warning is reported about the text of the builtin library. A C++ header that a `.k` file imports is C++. `--error` and `--forbid` with the code of a warning group cover the codes of the group. A warning that clang gives only under a flag is not reported in a header of the library.

These words are such words:

a. `-fPIE` and `-fpic`.

b. `-fsanitize*` and `-fopenmp*`.

c. `-fno-builtin*`, and `-ffreestanding`, which means `-fno-builtin`.

d. `-mmcu`.

#### 3.2.4 Optimization levels

DRIVER-79 `-O0` to `-O3`, `-Os`, `-Oz` and `-Og` are the levels of clang, and `-O` and `-Og` are `-O1`.

DRIVER-80 `-O3` links with thin link-time optimization.

DRIVER-81 `-O4` compiles as `-O3`. It links with full link-time optimization and whole-program devirtualization (see KS-TLC-0006 1.0-w01 3.2.6).

DRIVER-82 `-O4` assumes that C++ inputs follow the rules of C++ for reusing the storage of a polymorphic object.

DRIVER-83 An explicit `--lto=off|thin|full` wins over the level.

DRIVER-84 `kcc` keeps the levels of clang: its `-O4` is `-O3`, and it does no link-time optimization unless `-Xkairo --lto` asks.

#### 3.2.5 Flags with no effect

DRIVER-85 A flag that is accepted but has no effect is `U005W`, once for each flag.

DRIVER-86 `--help` and `--help-hidden` print the flags under headings, the common flags first in each.

DRIVER-87 `--help-hidden` adds these flags:

a. The flags with no effect, marked `[not implemented]`.

b. The compiler-development dumps and the test switches, which have a mark of their own.

#### 3.2.6 Pipeline control

DRIVER-88 The action of a run is chosen by the flag of the highest priority that is given, as table 3 lists in 3.2.6.

TABLE 3. Pipeline control

| Priority | Flag | The run |
|---|---|---|
| 1 | `--preprocess` | stops after preprocessing |
| 2 | `--syntax-only` | stops after parsing |
| 3 | `--type-check-only` | stops after Sema |
| 4 | `-c` | writes objects and does not link |
| 5 | `-S`, or `--emit=asm` alone | writes assembly |
| 6 | `--emit=llvm-ir` alone | writes the intermediate representation of LLVM |
| 7 | `--emit=llvm-bc` alone | writes LLVM bitcode |
| default | none | compiles and links |

DRIVER-89 `--emit` takes a comma list of `obj`, `asm`, `llvm-ir` and `llvm-bc`. Any other item is `U003E`.

DRIVER-90 `-S` beside an explicit `--emit` adds `asm`, and alone it replaces `obj`.

DRIVER-91 Each file writes `<module>.o`, `.s`, `.ll` or `.bc` under the object directory.

#### 3.2.7 Dumps

DRIVER-92 A dump flag does not change the action. Table 4 in 3.2.7 lists the dump flags.

TABLE 4. Dumps

| Flag | Output | Point |
|---|---|---|
| `--print-macros` | the macros | after preprocessing |
| `--print-ast=tree\|flat\|canonical` | the syntax tree (see KS-SYN-0001 1.0-w01 3.4) | after parsing |
| `--print-unchecked-assumptions` | the C++ calls of DRIVER-93 | after the checks |
| `--print-unsafe[=own\|all]` | each unsafe use and `ffi` use, one line each | after the checks, with no code generation |
| `--emit-headers=<dir>` | the interop headers (see KS-FFI-0001) | after Sema, and only without errors |

DRIVER-93 `--print-unchecked-assumptions` prints the C++ calls that are assumed not to move out of an argument (see KS-MEM-0002).

DRIVER-173 The value of `--print-unsafe` follows `=`, so a file name after the flag is an input.

#### 3.2.8 Parallelism

DRIVER-94 `--threads=N` sets the parallelism of a compile. 0, the default, is the number of logical processors, and `--cmax-threads` caps it.

DRIVER-95 `--sema-threads=N` and `--codegen-threads=N` set the threads of Sema and of code generation. 0, the default, is the value of `--threads`.

#### 3.2.9 Progress

DRIVER-96 `--progress=auto|always|never|lines` reports how far a run is, on the standard error, as table 5 lists in 3.2.9.

TABLE 5. Progress

| Value | Behavior |
|---|---|
| `auto` (the default) | as DRIVER-97 states |
| `always` | the status line regardless of those checks |
| `never` | nothing |
| `lines` | one plain line for each event |

DRIVER-97 With `auto`, a status line is shown when the standard error is a terminal and `TERM` is not `dumb`. Otherwise nothing is shown.

DRIVER-98 The status line is erased before diagnostics print.

### 3.3 Toolchain discovery

#### 3.3.1 Layout

DRIVER-99 An installed tree runs with no root flags. Everything is found relative to the toolchain prefix, as table 6 lists in 3.3.1.

DRIVER-100 The toolchain prefix is the directory that holds the directory of the binary. A symlink on `PATH` still finds its tree.

TABLE 6. Layout

| Root | Default | Flag or variable |
|---|---|---|
| resource directory of the C and C++ compiler | the highest version under `<prefix>/lib/clang/` | `--resource-dir` |
| builtin library | `<prefix>/lib/builtin` | `--builtins-dir` |
| standard library | `<prefix>/lib/std` | `--std-dir` |
| bundled sysroots | `<prefix>/sysroot/<triple>` | `--sysroot` |
| linker | `<prefix>/bin/kld` | none |
| inputs of the sysroot generator | `<prefix>/share/kairo/sysroot` | `$KAIRO_SYSROOT_SHARE` |
| cache of the sysroot generator | `sysroot` in the cache root | `$KAIRO_SYSROOT_CACHE` |
| project templates | `<prefix>/share/kairo/templates/` | none |

#### 3.3.2 Project templates

DRIVER-101 `kairo --init [dir]` creates a project in `dir`, the one input, or in the working directory when none is given. Two inputs are an error.

DRIVER-102 The project is named by the base name of `dir`. A path whose base name is empty, or that exists and is not a directory, is refused.

DRIVER-103 Where an identifier is needed, every byte of the name outside `[A-Za-z0-9_]` becomes `_`, and a leading digit gets a `_` before it.

EXAMPLE: `my-app` is `my_app`, and `9.lives` is `_9_lives`.

DRIVER-104 `--init` never overwrites. Every destination is checked before the first write.

DRIVER-105 If a destination exists, nothing is written, the first existing path is reported, and the exit status is 1.

DRIVER-106 A missing template is an error as well.

DRIVER-107 A write that fails removes every file already written and every directory that `--init` created, and exits with status 1. A project is therefore either complete or absent.

DRIVER-108 When every file is written, each is printed as `created <path>`, followed by the closing lines of the template.

DRIVER-174 `--emit-project` writes or updates `kairo_compile.json` in the working directory from its command line, and compiles nothing. The language server reads that file.

#### 3.3.3 Root discovery

DRIVER-109 A root that no flag gives is discovered, and a flag always wins.

DRIVER-110 A given `--resource-dir` is also searched for `builtin/` and `std/`, before the layout.

DRIVER-111 No builtin root is searched under `--no-builtins`. A root that `--builtins-dir` names is still registered.

DRIVER-112 No os, sys or std root is registered under `--no-oslib`, `--no-syslib` or `--no-stdlib`, with or without its directory flag.

Between the flag and the layout comes the library that an input lies in.

DRIVER-113 A Kairo input selects a library by its nearest pinned `module.k`, walking up from its directory. If that file says `module builtin` or `module kairo::std`, its directory becomes the builtin or std root.

DRIVER-114 A file of a checkout of the standard library is therefore checked against that checkout and not against the installed copy (see KS-SYN-0003 1.0-w01 3.3.8).

DRIVER-115 For DRIVER-113, directories compare by real path. Inputs in two different copies of one library select nothing.

DRIVER-116 When DRIVER-113 selects one library, the directory beside it whose `module.k` pins the other library becomes the root of that library. A flag for a library still wins for that library.

DRIVER-117 The directory of the runtime follows the builtin root.

DRIVER-118 A root that is still missing is `P008W`, and its note `P008N` names the flag to pass. `--help`, `--version` and the info queries do not print it.

#### 3.3.4 Library layers and --freestanding

DRIVER-119 The libraries are layers, in the order builtin, os, sys, std. Each is built on the ones before it.

DRIVER-120 A flag that takes a layer out needs the flags of every layer after it. A missing flag is `U031E`, which names the flags to add.

DRIVER-121 As an exception to DRIVER-120, `--no-builtins` may keep os, which is written without the builtin library.

DRIVER-122 A run that links Kairo code with `--no-default-libs` or `--no-crt` while builtin is in the build is `U032W`, which names what the program supplies. This holds on a target with an operating system other than the Unified Extensible Firmware Interface.

DRIVER-123 `--freestanding` takes no library out and implies none of `--no-builtins`, `--no-oslib`, `--no-syslib`, `--no-stdlib`, `--no-crt` or `--no-default-libs`.

DRIVER-124 `--freestanding` means that the program assumes no operating system:

a. C and C++ inputs are compiled freestanding.

b. C++ exceptions are off unless `-fexceptions` asks for them.

c. No sysroot is required.

d. Where no C startup is linked, the entry is the start code of the os layer.


No C startup is linked on a target with no operating system, on the Unified Extensible Firmware Interface, or with `--no-crt`.

DRIVER-125 The bare build is the explicit set `--no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs`.

#### 3.3.5 Sysroot selection

DRIVER-126 Without `--target`, the build compiles for the default target of the host (see KS-TLC-0010 1.0-w01 3.1).

DRIVER-127 An explicit `--target` is canonicalized once:

a. A glibc version in the triple (`-glibc2.28`, or `.2.28`) is taken off and used only to look up the sysroot.

b. A macOS triple with no macOS version gets a deployment floor of 11.0 on arm64 and 10.15 on x86_64.


DRIVER-128 `-m32` and `-m64` rewrite the architecture of the triple.

DRIVER-129 The sysroot is chosen as follows:

a. `--native`: the host is the sysroot, as DRIVER-130 states.

b. `--target`, or no `--sysroot`: the bundled sysroot, as DRIVER-131 states.

c. `--sysroot` without `--target`: that directory, as given.

d. No bundle and no `--sysroot`: the sysroot generator, as DRIVER-133 states.


DRIVER-130 Under `--native`, the bundle for the C library of the host still supplies the C++ standard library and the compiler runtime.

DRIVER-131 The bundled sysroot is `<prefix>/sysroot/<triple>`, or the one directory there that names the same target in another spelling.

DRIVER-170 With `--sysroot-exact`, the directory that `--sysroot` names is the sysroot, also under `--target`.

DRIVER-132 A bundle that is not a directory, or has no valid `SYSROOT.toml`, is `P007E`.

DRIVER-133 The cache of the sysroot generator is tried first, and then a build by the generator in the same process (see KS-BLD-0005):

a. A refusal is `P009E` and exit status 2.

b. `--no-sysroot-build` turns a missing root into that refusal.


DRIVER-134 A build by the generator that fails is `P010E` and exit status 3.

DRIVER-135 `--help`, `--version`, `--explain` and the info queries start no such build.

DRIVER-136 `P008W` is reported when no sysroot was found or the given one is not a directory. It is not reported when `--freestanding` asked for none or `--macos-sdk` stands in for one.

DRIVER-137 A sysroot built by `ksys` is found under `--freestanding` as it is otherwise.

DRIVER-138 For an Apple or MSVC target on a host of another operating system, the missing sysroot is `P008E` (see KS-BLD-0005 1.0-w01 3.8).

DRIVER-139 The use of the host's own headers and libraries depends on the mode, as table 7 lists in 3.3.5.

TABLE 7. Sysroot selection

| Mode | When | Effect |
|---|---|---|
| floor | as DRIVER-140 states | as DRIVER-141 states |
| native | `--native` | as DRIVER-144 states |
| hermetic | anything else | as DRIVER-145 states |

DRIVER-140 The floor mode applies on a Linux host, for the same architecture, with no `--target`, `--sysroot` or `--freestanding`.

DRIVER-141 In the floor mode, the system include and library dirs of the host are searched after the bundled sysroot. A header or library that the sysroot lacks comes from the host, while the C library never does.

DRIVER-142 In the floor mode, `LIBRARY_PATH`, `NIX_CFLAGS_COMPILE` and `NIX_LDFLAGS` are read.

DRIVER-143 In the floor mode, a header that resolves through a host dir is `P012W` in each of these cases:

a. A named include root is missing.

b. A named include root holds the first path component of the include but not the include.


DRIVER-144 In the native mode, the build uses the C library, headers and libraries of the host, with the bundled C++ standard library and compiler runtime.

DRIVER-145 In the hermetic mode, the build uses no host dir and no search path from the environment of the host. A cross build is the same on every machine.

DRIVER-146 `--pkg-config <name>` runs pkg-config and routes its words:

a. `-I` and `-isystem` to `--ffi-include`.

b. `-D` and `-U` to `--cxx-define` and `--cxx-undefine`.

c. `-L`, `-l`, `-pthread` and `-Wl,` to the link.


DRIVER-147 In the floor and native modes, an `-I` or `-L` that names a system dir of the host is dropped.

DRIVER-148 With `--target`, `--pkg-config` requires `PKG_CONFIG_SYSROOT_DIR` or `PKG_CONFIG_LIBDIR` (`U018E`).

DRIVER-149 A pkg-config query that fails is `U019E`.

### 3.4 Native inputs

#### 3.4.1 Classification

DRIVER-150 An input that clang accepts is classified as clang classifies it, and `-x` takes the type names of clang. Kairo adds `.k` and the link inputs.

DRIVER-151 The classes of inputs are those that table 8 lists in 3.4.1.

TABLE 8. Classification

| Class | Inputs | Handling |
|---|---|---|
| Kairo | `.k`, or `-x kairo` on a `.k` or on `-` | the pipeline |
| source | as DRIVER-152 states | compiled as a C or C++ input (see 3.4.2) |
| header | `.h`, `.hh`, `.hpp` and the other header types | precompiled to `<file>.pch`, never linked |
| link input | as DRIVER-153 states | the link |
| unsupported | as DRIVER-154 states | `U011E` |
| unknown | no recognized extension and no `-x`, or `-` without `-x` | `U011E`, which names `-x` |
| bad language | an `-x` that names no language | `U011E` |

DRIVER-152 The source class has C, C++, Objective-C, the intermediate representation of LLVM, preprocessed source, assembly (`.s`, `.S`) and the other sources that clang compiles.

DRIVER-153 A link input is a file with one of the extensions `o`, `obj`, `lib`, `a`, `so`, `dylib`, `dll`, `tbd` and `res`.

DRIVER-154 The unsupported class has a type that is not compiled, and `-x kairo` on a file that is not `.k`.

DRIVER-155 An unknown extension is an error.

DRIVER-169 `-x kairo -` reads the source of one module, `stdin`, from standard input. Its diagnostics name the file `<stdin>`.

#### 3.4.2 C and C++ inputs

DRIVER-156 Clang compiles a C or C++ input for the target of the build, against the sysroot of the build and at its optimization level. The objects of the input therefore match the Kairo objects of the same link.

DRIVER-157 The words of `--cxx-flags` reach only the compiles of C and C++ inputs.

KS-TLC-0010 1.0-w01 3.2.2 specifies the language standard.

DRIVER-158 In a hermetic build, `CPATH`, `C_INCLUDE_PATH`, `CPLUS_INCLUDE_PATH` and `OBJC_INCLUDE_PATH` are not read.

DRIVER-159 The errors of a C or C++ input are rendered as those of Kairo are (see KS-DIA-0001 1.0-w01 3.5). One bad input does not fail the next.

DRIVER-160 The linker of Kairo is the only linker, and no C or C++ compile links.

DRIVER-161 In a `--shared` link of the Executable and Linkable Format, a C or C++ input is compiled position independent unless a position-independence model was chosen. `-fpic`, `-fno-pic`, `--pic-level` or a word of `--cxx-flags` chooses one.

DRIVER-162 The runtime that a link carries compiles without the `--ffi-include`, `--cxx-define` and `--cxx-undefine` of the user.

DRIVER-163 These words of `--cxx-flags` remove the standard roots as clang does:

a. `-nostdinc` removes all of them.

b. `-nostdlibinc` removes all but the builtin headers of clang.

c. `-nostdinc++` removes libc++.


DRIVER-164 On a run that links, `-fuse-ld=lld` belongs to the link and does not reach the compiles.

DRIVER-172 On a run that links, `kcc` rejects every `-fuse-ld=` value but `lld`, a path included, and `--ld-path=`.

#### 3.4.3 Actions and output naming

DRIVER-165 A C or C++ input follows the action of the batch:

a. `-c` writes `.o`, and `-S` writes `.s`.

b. The `--emit` kinds write `.ll` and `.bc`.

c. `--preprocess` preprocesses to the standard output or to `-o`.

d. `--syntax-only` and `--type-check-only` both check the syntax only.


DRIVER-166 An input that has no such phase, such as the intermediate representation of LLVM under `--preprocess`, is skipped with `U012W`.

DRIVER-167 An output is named `<object dir>/<stem>.<ext>`.

DRIVER-168 The output of a header is `<file>.pch`, so `foo.h` writes `foo.h.pch`. It is kept in the working directory when the object directory is temporary.
