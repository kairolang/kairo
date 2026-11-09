# Driver

The driver turns a command line into a batch: it parses the flags, finds the roots of the toolchain and the sysroot, runs each input through the pipeline or hands it to the C and C++ compiler, and links. The steps of the pipeline are specified in [Pipeline.md](Pipeline.md#compilation-phases), and the link in [Linking.md](Linking.md).

## Driver phases

### Entry points

| Binary | Role |
|---|---|
| `kairo` | the compiler driver |
| `kcc` | a driver that takes a clang command line ([Interop.md](Interop.md)) |
| `kld` | the linker, run as a separate process ([Linking.md](Linking.md)) |

### A run

1. `--help`, `--help-hidden`, `--version` and `--explain <code>` print and exit.
2. The info queries print and exit without compiling, among them `--print-target-info`, `--print-dirs` and `--print-runtimes-revision`. `--print-target-info` needs no input.
3. A flag error is reported, and the run exits with status 1.
4. `--init` creates a project and exits, before any input is read ([Project templates](#project-templates)).
5. An `--input-encoding` other than UTF-8 is U009E. `--working-dir` changes the working directory before anything reads it, and is U010E if it cannot.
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
- Objects go to `--cache-dir` and are kept. Without it, a run that links uses a temporary directory that is removed after the link, or `<output>.kobj` under `--save-temps`; a run that does not link uses the working directory.
- With `--emit` kinds besides `obj` on a run that links, objects are still produced for the link. The listed kinds are outputs, written beside the executable when no `--cache-dir` is given.
- `--emit-scope=graph`, the default, writes objects for every Kairo file that the run reaches. `--emit-scope=inputs` writes them for the files of the command line only.
- In a run that reaches code generation, two C or C++ inputs with one stem, or two headers with one file name, are U013E. A Kairo input of the same stem writes `<stem>.k.<ext>` and does not clash.

### Runtime and the Kairo library

The runtime is the C and C++ sources in the `rt` directory beside the builtin library. The driver compiles them for the program and caches the objects under the cache root.

`--kairo-lib`, which `kcc` sets when it links, links builtin, std and the runtime from a library that the driver makes on first use, once per target and set of options, and kept under the cache root. Its objects are linked lazily, so a run's own copy of builtin wins ([Linking.md](Linking.md)).

The cache root is `$KAIRO_CACHE_DIR`, else `$XDG_CACHE_HOME/kairo`, else `~/.cache/kairo`, else `%LOCALAPPDATA%/kairo`. With no root, nothing is cached.

### The heap behind malloc and operator new

`--heaplib=kairo|libc` (`-heaplib=` for `kcc`) picks the heap that serves C `malloc` and C++ `operator new`. Unset, it is `kairo` when the link holds Kairo code and `libc` otherwise. Any other value is U003E.

- A link that holds Kairo code links the runtime whole. Under `kairo`, the runtime's allocator replaces `malloc`, `free` and `operator new`. Under `libc`, Kairo's own allocations still come from the runtime's allocator, and `malloc` and `operator new` stay those of the C and C++ libraries.
- A link with no Kairo code links the runtime's heap alone under `kairo`, with no builtin, std or other runtime object, and nothing of Kairo's under `libc`.

The replacement happens only where the runtime's allocator can override: ELF and WebAssembly targets replace the C heap and `operator new`; MinGW replaces `operator new` and `delete` only; Apple, MSVC and NetBSD targets keep the system heap under either value.

## Flags

`kairo --help` lists the flags.

Accepted spellings are `--flag`, `--flag=value`, `--flag value`, short flags and clusters (`-abc`), joined short values (`-ofile`), and long flags with a single dash for the prefixes `W O f m X s D A E F g I L l Z` (`-Wall`, `-O2`, `-march=...`, `-DFOO=1`). `--` ends the options. `-` is the standard input. `-x <lang>` (`--language`) tags every following input until the next `-x`, and `-x none` restores classification by extension. A limit is spelled `--c<name>=<value>`, for example `--cmax-errors=50`.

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

### Root discovery

A root that no flag gives is discovered. A flag always wins. A given `--resource-dir` is also searched for `builtin/` and `std/`, before the layout. No builtin root is searched under `--no-prelude` or `--freestanding`, and no std root under `--no-stdlib` or `--freestanding`.

## Native inputs

### Classification

An input that clang accepts is classified as clang classifies it, and `-x` takes clang's type names. Kairo adds `.k` and the link inputs.

An unknown extension is an error.

