# Sysroots

A sysroot holds what a target needs beyond the compiler: the headers and libraries of the C library, the C++ standard library, and the compiler runtime. The sysroot of a target is generated on demand, by `--target`, from inputs that ship with the toolchain. Apple's SDK and Microsoft's MSVC and Windows SDK are never shipped or generated: on macOS and on Windows the installed SDK is used, and cross-compiling to either needs an SDK that the user supplies, with `--sysroot` or with `--input` to `ksys`.

## ksys

`ksys` builds a sysroot for a target name from the input tree of the release, `share/kairo/sysroot/`. It builds with the tools of the toolchain and uses no network. The compiler runs the same generator in its own process when `--target T` is given without `--sysroot` and no sysroot for `T` is installed or cached ([Driver.md](Driver.md#sysroot-selection)).

```text
ksys probe    <target>
ksys ensure   <target> [--glibc=X.Y] [--input DIR]
ksys build    <target> [--glibc=X.Y] [--input DIR] [--libc-only] --out DIR
ksys tables   <target> --out DIR
ksys validate <dir>
ksys verify-share
ksys ls | gc | rm <name>
```

| Command | What it does |
|---|---|
| `probe` | parses the target and runs the first checks on it; prints a table |
| `ensure` | prints the path of the cached sysroot, after building it if it is missing |
| `build` | builds into `DIR`, with no cache; `--libc-only` builds the C library stages only |
| `tables` | writes the build tables of the target's runtimes, and builds nothing |
| `validate` | checks a sysroot ([Validation](#validation)) |
| `verify-share` | hashes every input of the input tree again |
| `ls`, `gc`, `rm` | list the cached sysroots by name, drop the ones that no name refers to, drop one |

The global options are `--share DIR`, `--cache DIR`, `-j N` (`--jobs N`) and `-q`; `--help`, `--version` and `--print-runtimes-revision` print and exit. The exit status is 0 for success, 1 for a usage error, 2 for a refusal and 3 for a build or validation failure. A refusal is P009E, with a note P009N where it has one; a build failure is P010E.

## Names

A target has two spellings, which are kept apart:

- the name, such as `armv7-linux-musl`, `x86_64-linux-gnu-glibc2.31` or `wasm32-wasi`: the name of the sysroot's directory, the `triple` of its manifest, and what `--target` is matched against;
- the clang triple, such as `armv7-unknown-linux-musleabihf` or `x86_64-unknown-linux-gnu`: what the C and C++ compiles of the target are given.

A name is `<arch>-<os>[-<env>][-glibc<ver>]`. The vendor is dropped, except that BSD names keep `unknown` and macOS names keep `apple`. `ksys` accepts either spelling. Input that matches several targets is an error that lists the candidates.

A triple names a target when its operating system and environment belong to one of the families: Linux with musl or glibc, Windows with MinGW or MSVC, FreeBSD, NetBSD, WASI and macOS. A glibc version is written `-glibc<X.Y>`, or as a suffix `.<X.Y>` on the environment: `x86_64-linux-gnu.2.17` is `x86_64-linux-gnu-glibc2.17`. 32-bit Arm on Linux is always hard-float; a soft-float environment (`musleabi`, `gnueabi`) is refused, and so is an unknown Linux environment.

Whether a target can be built is asked after it is named, and each refusal is a P009E of its own ([Refusals](#refusals)).

## Inputs

The input tree is the directory that `--share` names, else `$KAIRO_SYSROOT_SHARE`, else `<prefix>/share/kairo/sysroot`. It records a hash for every input, and `ksys verify-share` computes them again. The revision of the runtimes in the tree must equal the one that the compiler was built from, which `--print-runtimes-revision` prints; a mismatch is a refusal.

A sysroot is built in stages: the headers of the C library, the compiler runtime, the libraries of the C library, the C++ runtimes, the layout, the manifest, and validation. Each stage is cached under its own key and skipped when its result exists. A stage that failed keeps its log and is retried on the next run. Nothing comes from the host: every compile is made against the sysroot that is being built.

## Layout

A generated sysroot is laid out by the family of its target:

- musl and glibc: `include/` (the C headers and `c++/v1`), `lib/` (the C library, its start-up objects and the archives of the runtimes), and `compiler-rt/lib/<triple>/`;
- `windows-gnu`: `include/`, `lib/` (the C runtime, the import libraries, and the C++ standard library and unwinder as archives), and `compiler-rt/lib/windows/`;
- FreeBSD and NetBSD: `usr/include` and `usr/lib` of the base system, `libcxx/`, and `compiler-rt/lib/`;
- WASI: the WASI layout, and `compiler-rt/lib/wasm32-unknown-wasi/`;
- `windows-msvc`: `include/c++/v1`, `lib/`, `compiler-rt/lib/windows/` and `msvc/`;
- macOS: the layout of the SDK, with `usr/include/c++/v1` and the C++ standard library as an archive.

### SYSROOT.toml

`SYSROOT.toml`, at the root of a sysroot, is its manifest. Where one exists it is the authority for the link ([Linking.md](Linking.md#sysroot-shapes)). It is flat TOML: strings, booleans, and arrays of strings, which may span lines, with `#` comments. Table headers are skipped and unknown keys are ignored. `sysroot` is resolved against the directory of the manifest, and every other path against the resolved sysroot.

| Key | Type | Meaning |
|---|---|---|
| `triple` | string | the name of the target that the sysroot is for |
| `clang_triple` | string | the triple given to C and C++ compiles in place of the name's, when present |
| `glibc_version` | string | the glibc that the C library of the sysroot is; empty for other C libraries |
| `sysroot` | string | the root directory; the default is `.` |
| `rtlib`, `unwindlib` | string | the runtime library and the unwind library ([Linking.md](Linking.md#runtime-choice)) |
| `static` | bool | a sysroot for static linking only, as with musl: on ELF, `--shared` is not available |
| `include_dirs`, `lib_dirs` | array | search dirs |
| `crt_startup`, `crt_end` | array | the C runtime start-up and end objects |
| `libc_link`, `libcxx_link` | array | the link words for the C library and for the C++ standard library |
| `cc_defines` | array | the macros that the prebuilt C++ standard library was built with |
| `redistributable`, `local_only` | bool, array | marks on a sysroot staged from an SDK ([Licensing](#licensing-of-generated-sysroots)); the compiler does not read them |

The manifest also records `llvm_version`, `family`, `resource_dir`, `linker`, `has_libcxx`, `cc_isolation` and `extra_cflags`. A manifest whose `triple` names another target is rejected at the link. A manifest whose `llvm_version` has another major than the toolchain's LLVM is rejected wherever it is read: at the link, by `ksys validate` and in the lookup of a bundled sysroot. A sysroot's prebuilt libc++, libunwind and compiler-rt builtins come from the LLVM it records, and runtimes of another major link without a diagnostic and compute wrong results. A manifest with no `llvm_version` is not checked.

A generated sysroot also holds `.kairo-sysroot.json`, with the facts of its build: the inputs and their hashes, the components whose licence texts were copied, the clang triple, and the version of the generator. Two builds from the same inputs and the same toolchain write the same two files, byte for byte.

## Validation

`ksys validate DIR` checks a sysroot, and a generated sysroot is checked in the same way before it is published. The checks run in order, and a failure exits with a nonzero status:

1. structure: the manifest, the directories that it names, and the linker scripts in its library directories, each of whose files must be found inside the sysroot: an absolute path is read inside the sysroot, a bare name beside the script or in a library directory;
2. the toolchain accepts the sysroot;
3. C, C++ and Kairo test programs are built against it, from the manifest alone;
4. the programs are run where the host can run them: natively, under an emulator found on `PATH`, or not at all. A program that is not run is printed as skipped and never as passed.

Before the builtins are compiled, each `assert_compiles` entry of every quirk that applies to the target is compiled for it at -O0 and at -O2; one that does not compile fails the build (P010E) with the quirk and the entry. A quirk with `post_archive` is refused (P009E) for a generated sysroot.

## Cache

The cache is `$KAIRO_SYSROOT_CACHE`, else `sysroot` under the cache root of the toolchain ([Driver.md](Driver.md#runtime-and-the-kairo-library)). A finished sysroot is found there by its name, under `--freestanding` as well. Concurrent `ksys ensure` runs for one sysroot wait for one another. `ksys gc` also drops the results of stages that are older than 30 days.

## SDK families

The sysroots of macOS and of `windows-msvc` targets are staged from an SDK, with a part that ships with the toolchain laid over it.

- macOS: the SDK is `--input`, else, on a macOS host, the installed one (`SDKROOT`, `DEVELOPER_DIR`, the selected developer tools).
- MSVC: the SDK tree is `--input`, else `$XWIN`, else `$MSVC_CACHE` or the cache of the toolchain. With none of them, on a Windows host that has the C++ tools of Visual Studio, the installed SDK is staged. Otherwise the refusal names the command to run. The SDK is a licensed download and is never fetched silently.

`--target` for an Apple or MSVC target, on a host of another operating system and with no `--sysroot` and no cached sysroot, is P008E.

## Refusals

A target is refused, with exit status 2, among other cases when:

- its backend is not part of the toolchain;
- the revision of the runtimes in the input tree does not match the compiler;
- its family has no port for its architecture;
- the glibc version asked for is below the floor, or is not in the shipped set;
- an input is missing, or its hash does not match;
- the build tables of the runtimes do not cover the target.

A stage that fails exits with status 3 and names its log.

## Shipped roots

A release ships the prebuilt sysroots of its own host only, under `<prefix>/sysroot/<name>/`. The sysroot of every other target is built by `ksys` from the input tree, which ships beside them ([BuildSystem.md](BuildSystem.md#release-packaging)). The sysroots of Apple and MSVC targets are never packaged. Nothing is fetched from a network at any point.

## Licensing of generated sysroots

A generated sysroot is something that a user may redistribute, inside a container image for example, so it carries its own notices.

- For every input that was used, the license texts of that component are copied into `LICENSES/` of the sysroot: musl, the Linux user-space API headers, glibc, mingw-w64, the FreeBSD and NetBSD base systems, wasi-libc, and the LLVM runtimes.
- `.kairo-sysroot.json` lists the components whose licence texts were copied. The build of a sysroot is refused when an input has no licence entry.
- A sysroot staged from an Apple or Microsoft SDK gets no `LICENSES/` copy and is marked in its manifest: `redistributable = false` for Apple, and `local_only = ["msvc"]` for MSVC. Such a sysroot is kept only in the local cache, and release packaging refuses to ship one.
