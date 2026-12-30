# Sysroots

Document identifier: KS-BLD-0005  
Issue: 1.0-w01  
Date: 2026-12-22  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: SYSROOT  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What a sysroot holds and where it comes from

A sysroot holds what a target needs beyond the compiler. It holds the headers and libraries of the C library, the C++ standard library, and the compiler runtime. The sysroot of a target is generated on demand, by `--target`, from inputs that ship with the toolchain.

The software development kit of Apple, and the MSVC and Windows software development kits of Microsoft, are never shipped or generated. On macOS and on Windows, the installed software development kit is used. A cross-compile to either needs a software development kit that the user supplies, with `--sysroot` or with `--input` to `ksys`.

## 3 Requirements

### 3.1 The generator ksys

#### 3.1.1 What ksys builds from, and when the compiler runs the generator

SYSROOT-1 The program `ksys` builds a sysroot for a target name from the input tree of the release, `share/kairo/sysroot/`.

SYSROOT-2 The program `ksys` builds with the tools of the toolchain and uses no network.

SYSROOT-3 The compiler runs the same generator in its own process when all of these hold:

a. The option `--target T` is given.

b. The option `--sysroot` is not given.

c. No sysroot for `T` is installed or cached.


KS-TLC-0002 1.0-w01 3.3.5 states how the compiler selects a sysroot.

#### 3.1.2 Commands

SYSROOT-4 The program `ksys` has these commands:

```text
ksys probe    <target>
ksys ensure   <target> [--glibc=X.Y] [--input DIR]
ksys build    <target> [--glibc=X.Y] [--input DIR] [--libc-only] --out DIR
ksys tables   <target> --out DIR
ksys validate <dir>
ksys verify-share
ksys ls | gc | rm <name>
```


SYSROOT-5 Each command of `ksys` does what table 1 lists in 3.1.2.

TABLE 1. Commands

| Command | What it does |
|---|---|
| `probe` | parses the target, runs its first checks and prints a table |
| `ensure` | builds the cached sysroot if it is missing, then prints its path |
| `build` | builds into `DIR`, with no cache |
| `build --libc-only` | builds only the stages of the C library |
| `tables` | writes the build tables of the target's runtimes, and builds nothing |
| `validate` | checks a sysroot, as 3.6 states |
| `verify-share` | hashes every input of the input tree again |
| `ls` | lists the cached sysroots by name |
| `gc` | drops the cached sysroots that no name refers to |
| `rm` | drops one cached sysroot |

#### 3.1.3 Global options and exit status

SYSROOT-6 The program `ksys` has these global options:

a. `--share DIR`.

b. `--cache DIR`.

c. `-j N`, also written `--jobs N`.

d. `-q`.


SYSROOT-7 The options `--help`, `--version` and `--print-runtimes-revision` print and exit.

SYSROOT-8 The exit status of `ksys` is one of these:

a. 0 for success.

b. 1 for a usage error.

c. 2 for a refusal.

d. 3 for a failure of a build or of a validation.


SYSROOT-9 A refusal is `P009E`, with a note `P009N` where the refusal has one.

SYSROOT-10 A build failure is `P010E`.

### 3.2 Names

SYSROOT-11 A target has two spellings, which are kept apart:

a. The name, such as `armv7-linux-musl`, `x86_64-linux-gnu-glibc2.31` or `wasm32-wasi`.

b. The clang triple, such as `armv7-unknown-linux-musleabihf` or `x86_64-unknown-linux-gnu`.


SYSROOT-12 The name is all of these:

a. The name of the directory of the sysroot.

b. The value of `triple` in the manifest of the sysroot.

c. The value that `--target` is matched against.


SYSROOT-13 The C and C++ compiles of the target get the clang triple.

SYSROOT-14 A name has the form `<arch>-<os>[-<env>][-glibc<ver>]`.

SYSROOT-15 A name has no vendor, except that FreeBSD, NetBSD and `uefi` names keep `unknown` and macOS names keep `apple`.

SYSROOT-16 The program `ksys` accepts either spelling of a target.

SYSROOT-17 Input that matches more than one target is an error that lists the candidates.

SYSROOT-18 A triple names a target when its operating system and environment belong to one of these families:

a. Linux with musl or glibc.

b. Windows with MinGW or MSVC.

c. FreeBSD.

d. NetBSD.

e. The WebAssembly System Interface.

f. macOS.

g. `uefi`.


SYSROOT-19 A glibc version is written `-glibc<X.Y>`, or as a suffix `.<X.Y>` on the environment.

EXAMPLE: The triple `x86_64-linux-gnu.2.17` names the target `x86_64-linux-gnu-glibc2.17`.

SYSROOT-20 32-bit Arm on Linux is always hard-float. The program `ksys` refuses a soft-float environment, which is `musleabi` or `gnueabi`.

SYSROOT-21 The program `ksys` refuses an unknown Linux environment.

SYSROOT-22 Whether a target can be built is decided after the target is named, and each refusal is a `P009E` of its own (see 3.9).

### 3.3 Input tree

SYSROOT-23 The input tree is the directory that `--share` names. Without `--share`, it is the directory that `$KAIRO_SYSROOT_SHARE` names. With neither, it is `<prefix>/share/kairo/sysroot`.

SYSROOT-24 The input tree records a hash for every input, and `ksys verify-share` computes the hashes again.

SYSROOT-25 The revision of the runtimes in the input tree shall equal the revision that the compiler was built from.

SYSROOT-26 The option `--print-runtimes-revision` prints the revision of the runtimes that the compiler was built from.

SYSROOT-27 A mismatch of the two revisions of SYSROOT-25 is a refusal.

### 3.4 Stages of a build

SYSROOT-28 A sysroot is built in these stages:

a. The headers of the C library.

b. The compiler runtime.

c. The libraries of the C library.

d. The C++ runtimes.

e. The layout.

f. The manifest.

g. Validation.


SYSROOT-29 Each stage is cached under its own key and is skipped when its result exists.

SYSROOT-30 A stage that failed keeps its log and is retried on the next run.

SYSROOT-31 Nothing in a build comes from the host. Every compile is made against the sysroot that the build makes.

### 3.5 Layout

#### 3.5.1 Layout by the family of the target

SYSROOT-32 The layout of a generated sysroot depends on the family of its target.

SYSROOT-33 A generated musl or glibc sysroot has this layout:

a. `include/` holds the C headers and `c++/v1`.

b. `lib/` holds the C library, its start-up objects and the archives of the runtimes.

c. `compiler-rt/lib/<triple>/` is present.


SYSROOT-34 A generated `windows-gnu` sysroot has this layout:

a. `include/` is present.

b. `lib/` holds the C runtime and the import libraries.

c. `lib/` also holds the C++ standard library and the unwinder, as archives.

d. `compiler-rt/lib/windows/` is present.


SYSROOT-35 A generated FreeBSD or NetBSD sysroot has this layout:

a. `usr/include` and `usr/lib` are those of the base system.

b. `libcxx/` is present.

c. `compiler-rt/lib/` is present.


SYSROOT-36 A sysroot generated for the WebAssembly System Interface has the layout of that interface, and `compiler-rt/lib/wasm32-unknown-wasi/`, or `compiler-rt/lib/wasm32-unknown-wasip2/` for `wasm32-wasip2`.

SYSROOT-37 A generated `windows-msvc` sysroot has `include/c++/v1`, `lib/`, `compiler-rt/lib/windows/` and `msvc/`.

SYSROOT-38 A generated macOS sysroot has the layout of the software development kit, with `usr/include/c++/v1` and with the C++ standard library as an archive.

SYSROOT-86 A generated `uefi` sysroot has this layout:

a. `include/` holds the interface headers of EDK2.

b. `lib/` holds `libclang_rt.builtins.a`.

c. The sysroot has no C library, no `compiler-rt/` and no C++ runtimes.

#### 3.5.2 Manifest of a sysroot

SYSROOT-39 The file `SYSROOT.toml`, at the root of a sysroot, is the manifest of the sysroot. Where a manifest exists, it is the authority for the link.

KS-TLC-0006 1.0-w01 3.5.2 states the shapes of a sysroot at the link.

SYSROOT-40 The manifest is a flat `.toml` file with these values:

a. Strings.

b. Booleans.

c. Arrays of strings, which can span lines.


SYSROOT-41 The manifest can hold comments that begin with `#`.

SYSROOT-42 The compiler skips table headers in the manifest and ignores unknown keys.

SYSROOT-43 The value of `sysroot` is resolved against the directory of the manifest. Every other path is resolved against the resolved `sysroot`.

SYSROOT-44 The manifest has the keys that table 2 lists in 3.5.2.

TABLE 2. Keys of `SYSROOT.toml`

| Key | Type | Meaning |
|---|---|---|
| `triple` | string | the name of the target that the sysroot is for |
| `clang_triple` | string | replaces the triple of the name in C and C++ compiles |
| `glibc_version` | string | the glibc version, empty for other C libraries |
| `sysroot` | string | the root directory, with the default `.` |
| `rtlib` | string | the runtime library |
| `unwindlib` | string | the unwind library |
| `static` | bool | a sysroot for static linking only, as with musl |
| `include_dirs`, `lib_dirs` | array | search directories |
| `crt_startup`, `crt_end` | array | the start-up and end objects of the C runtime |
| `libc_link` | array | the link words for the C library |
| `libcxx_link` | array | the link words for the C++ standard library |
| `cc_defines` | array | the macros that built the prebuilt C++ standard library |
| `redistributable` | bool | a mark on a sysroot staged from a software development kit |
| `local_only` | array | a mark on a sysroot staged from a software development kit |

SYSROOT-45 The compiler gives C and C++ compiles the value of `clang_triple` when the manifest has that key.

KS-TLC-0006 1.0-w01 3.5.4 states how the runtime library and the unwind library are chosen.

SYSROOT-46 On the Executable and Linkable Format, `--shared` is not available with a sysroot whose manifest has `static` set.

SYSROOT-47 The compiler does not read `redistributable` and `local_only`. Clause 3.11 states what they mark.

SYSROOT-48 The manifest also records `llvm_version`, `family`, `resource_dir`, `linker`, `has_libcxx`, `cc_isolation` and `extra_cflags`.

SYSROOT-49 A manifest whose `triple` names another target is rejected at the link.

SYSROOT-50 A manifest whose `llvm_version` has another major version than the LLVM of the toolchain is rejected in each of these places:

a. At the link.

b. By `ksys validate`.

c. In the lookup of a bundled sysroot.


The prebuilt libc++, libunwind and compiler-rt builtins of a sysroot come from the LLVM that its manifest records. Runtimes of another major version do not match the code that the toolchain compiles.

SYSROOT-51 A manifest with no `llvm_version` is not checked against SYSROOT-50.

SYSROOT-52 A generated sysroot also holds `.kairo-sysroot.json`, with these facts of its build:

a. The inputs and their hashes.

b. The components whose license texts were copied.

c. The clang triple.

d. The version of the generator.


SYSROOT-53 Two builds from the same inputs and the same toolchain write the same `SYSROOT.toml` and the same `.kairo-sysroot.json`, byte for byte.

### 3.6 Validation

#### 3.6.1 Checks of a sysroot

SYSROOT-54 The command `ksys validate DIR` checks a sysroot. A generated sysroot is checked in the same way before it is published.

SYSROOT-55 The checks run in this order:

a. The structure, which has these parts:

(1) The manifest.

(2) The directories that the manifest names.

(3) The linker scripts in the library directories of the sysroot.

b. The toolchain accepts the sysroot.

c. C, C++ and Kairo test programs are built against the sysroot, from the manifest alone.

d. The test programs are run where the host can run them.


SYSROOT-56 A check that fails exits with a nonzero status.

SYSROOT-57 Each file that a linker script of the sysroot names shall be found inside the sysroot.

SYSROOT-58 For a file that a linker script names, an absolute path is read inside the sysroot. A bare name is read beside the script or in a library directory.

SYSROOT-59 A test program is run natively, or under an emulator found on `PATH`, or not at all.

SYSROOT-60 A test program that is not run is printed as skipped, and never as passed.

#### 3.6.2 Fields assert_compiles and post_archive of a quirk

SYSROOT-61 Each `assert_compiles` entry of every quirk that applies to the target is compiled for the target before the builtins are compiled. It is compiled at `-O0` and at `-O2`.

SYSROOT-62 An `assert_compiles` entry that does not compile fails the build with `P010E`, which names the quirk and the entry.

SYSROOT-63 A quirk with `post_archive` is refused with `P009E` for a generated sysroot.

### 3.7 Cache

SYSROOT-64 The cache is `$KAIRO_SYSROOT_CACHE`. When the variable is not set, the cache is `sysroot` under the cache root of the toolchain.

KS-TLC-0002 1.0-w01 3.1.6 states the cache root of the toolchain.

SYSROOT-65 A finished sysroot is found in the cache by its name, also under `--freestanding`.

SYSROOT-87 A cached sysroot that `ksys` built and that carries no stamp of its share is a miss, and it is built again. A sysroot made by hand, or one that `ksys` built elsewhere and that is linked into the cache, is served as it is.

SYSROOT-66 Concurrent runs of `ksys ensure` for one sysroot wait for one another.

SYSROOT-67 The command `ksys gc` also drops the results of stages that are older than 30 days.

### 3.8 SDK families

SYSROOT-68 The sysroots of macOS and of `windows-msvc` targets are staged from a software development kit. A part that ships with the toolchain is laid over the software development kit.

SYSROOT-69 For macOS, the software development kit is the directory of `--input`. Without `--input`, on a macOS host, it is the installed software development kit, which `SDKROOT`, `DEVELOPER_DIR` or the selected developer tools name.

SYSROOT-70 For MSVC, the software development kit tree is the directory of `--input`. Without `--input`, it is the first of these that is present:

a. `$XWIN`.

b. `$MSVC_CACHE`, or the cache of the toolchain.

c. On a Windows host that has the C++ tools of Visual Studio, the installed software development kit.


SYSROOT-71 When no software development kit tree for MSVC is present, the refusal names the command to run.

SYSROOT-72 The software development kit for MSVC is a licensed download, and it is never fetched silently.

SYSROOT-73 The option `--target` for an Apple or MSVC target is `P008E` when all of these hold:

a. The host has another operating system than the target.

b. The option `--sysroot` is not given.

c. No sysroot for the target is cached.

d. The option `--freestanding` is not given.

### 3.9 Refusals

SYSROOT-74 Among the cases in which a target is refused, with exit status 2, are these:

a. The backend of the target is not part of the toolchain.

b. The revision of the runtimes in the input tree does not match the compiler.

c. The family of the target has no port for its architecture.

d. The requested glibc version is lower than the floor, or is not in the shipped set.

e. An input is missing, or its hash does not match.

f. The build tables of the runtimes do not cover the target.


SYSROOT-75 A stage that fails exits with status 3 and names its log.

### 3.10 Shipped roots

SYSROOT-76 A release ships the prebuilt sysroots of its own host only, under `<prefix>/sysroot/<name>/`.

SYSROOT-77 The program `ksys` builds the sysroot of every other target from the input tree, which ships beside the prebuilt sysroots.

KS-BLD-0002 1.0-w01 3.4 states how a release is packaged.

SYSROOT-78 The sysroots of Apple and MSVC targets are never packaged.

SYSROOT-79 Nothing is fetched from a network at any point.

### 3.11 Licensing of generated sysroots

A user can redistribute a generated sysroot, for example inside a container image. A generated sysroot therefore carries its own notices.

SYSROOT-80 For every input that a build used, the build copies the license texts of the component into `LICENSES/` of the sysroot.

SYSROOT-81 The components with license texts are these:

a. musl.

b. The headers of the Linux user-space programming interface.

c. glibc.

d. mingw-w64.

e. The base systems of FreeBSD and NetBSD.

f. wasi-libc.

g. The LLVM runtimes.

h. The interface headers of EDK2.


SYSROOT-82 The build of a sysroot is refused when an input has no license entry.

SYSROOT-83 A sysroot staged from a software development kit of Apple or Microsoft gets no copy in `LICENSES/` and is marked in its manifest. The mark is `redistributable = false` for Apple and `local_only = ["msvc"]` for MSVC.

SYSROOT-84 A sysroot staged from a software development kit of Apple or Microsoft is kept only in the local cache.

SYSROOT-85 Release packaging refuses to ship a sysroot staged from a software development kit of Apple or Microsoft.
