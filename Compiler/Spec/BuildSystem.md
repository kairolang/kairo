# Build system

Document identifier: KS-BLD-0002  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: BUILDSYS  
Status: implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and related pages

This page specifies how the toolchain is built and packaged, and how it is staged into a tree that runs with no root flags.

The build instructions at the root of the repository describe how to build from source. KS-TLC-0010 1.0-w01 3.1 specifies the targets and the floors of the processor. KS-BLD-0004 specifies why the repository builds itself.

## 3 Requirements

### 3.1 The build with build.py

#### 3.1.1 The build and its seed compiler

The build of the toolchain is `build.py`. The toolchain is Kairo source, and a released compiler, the *seed*, builds it (see KS-BLD-0004).

BUILDSYS-1 The seed is the first of these that is present:

a. The compiler that `--kairo` names.

b. The compiler that `$KAIRO_SEED` names.

c. The newest staged compiler.


BUILDSYS-2 The first build also builds LLVM (see 3.3), which needs CMake and Ninja.

EXAMPLE: These commands build the release profile and the debug profile.

```bash
python3 build.py --release kairo kcc   # seed, then staging, then release
python3 build.py --debug kairo kcc     # the debug profile
```

#### 3.1.2 Libraries and output tree

BUILDSYS-3 The tree is compiled against its own builtin and standard libraries, and not against those of the seed.

BUILDSYS-4 The flag `--lib-dir DIR` names another library root.

BUILDSYS-5 The flag `--out` names the output tree. The build refuses an output whose `bin/` holds the compiler that does the build.

#### 3.1.3 Printing a build without running it

BUILDSYS-6 The flag `--print-jobs` prints the compile jobs and the link that a build would run, and builds nothing.

BUILDSYS-7 The flag `--print-command` prints the exact `kairo` command line of each tool and stops before the compile.

#### 3.1.4 Targets

BUILDSYS-8 The build has the targets that table 1 lists in 3.1.4.

TABLE 1. Targets

| Target | What it is |
|---|---|
| `kairo` | the compiler driver |
| `kcc` | the driver that takes a clang command line |
| `kld` | the linker driver |
| `kfmt` | the formatter |
| `ksys` | the sysroot generator |
| `kals` | the language server |
| `kunit` | the runner of the tests inside modules, which is not staged |


The six tools other than `kunit` are the toolchain that a release ships.

BUILDSYS-9 The build of any of these six tools stages the tree (see 3.2).

#### 3.1.5 Pipeline

BUILDSYS-10 A build runs in one of these ways:

a. With `--debug`, the release compiler builds the tools into `build/<triple>/debug`.

b. In release, which is the default, the build has the two steps of BUILDSYS-11.

c. With `--target T`, for a target this host cannot run, the release compiler builds the `build/<triple>/release` of T directly.


In item c. the release compiler is that of the host, and the build has no staging step.

BUILDSYS-11 A release build has these steps:

a. The seed builds `kairo` alone into a staging tree.

b. The staging compiler builds the toolchain into `build/<triple>/release`.


BUILDSYS-12 On Linux the release tree is that of the static musl triple, which still runs on the host.

BUILDSYS-13 A failure at any step of a release build restores the previous release tree and exits with a nonzero status.

#### 3.1.6 Toolchain linkage

BUILDSYS-14 The toolchain links LLVM in the way that table 2 lists in 3.1.6.

TABLE 2. Toolchain linkage

| Host | LLVM linkage |
|---|---|
| Linux, macOS | shared: one copy of LLVM and clang in `lib/`, and thin binaries |
| Windows | static |
| every cross target | static |


BUILDSYS-15 The toolchain links the Kairo fork of llvm-project and never a system LLVM. A missing fork is an error.

#### 3.1.7 Cross targets

BUILDSYS-16 The flag `--target T` builds a tree for another target on this host.

BUILDSYS-17 The script `Scripts/cross_llvm.py` builds the LLVM of that tree for the target, and the linkage is static.

BUILDSYS-18 The tree and the LLVM that it links share the processor floor of the target (see KS-TLC-0010 1.0-w01 3.1.6).

### 3.2 Staged trees

#### 3.2.1 Contents of a staged tree

A build ends by staging: the build tree becomes a toolchain that runs with no root flags (see KS-TLC-0002 1.0-w01 3.3).

BUILDSYS-19 A staged tree holds the contents that table 3 lists in 3.2.1.

TABLE 3. Contents of a staged tree

| Path | Contents |
|---|---|
| `bin/` | the tools, and the clang, lld and LLVM binaries that they use |
| `lib/clang/<version>` | the resource directory of the C and C++ compiler |
| `lib/builtin`, `lib/std`, `lib/rt` | the builtin library, the standard library and the runtime |
| `sysroot` | the bundled sysroots |


The clang, lld and LLVM binaries of `bin/` serve the toolchain and its tests.

BUILDSYS-20 The directory of the runtime shall be beside that of the builtin library, because the compiler finds it there.

#### 3.2.2 Symlinks and copies in a staged tree

BUILDSYS-21 In a debug tree, `lib/builtin`, `lib/std` and `lib/rt` are relative symlinks into the source tree, so a debug compiler reads the current library sources.

BUILDSYS-22 In a debug tree on Linux, the shared LLVM libraries are symlinks to the LLVM build.

BUILDSYS-23 A release tree copies the libraries and stays relocatable, and a Windows tree always copies them.

BUILDSYS-24 Staging copies a file only when the file is missing or older than its source, so a repeated staging changes nothing.

#### 3.2.3 Relocation

BUILDSYS-25 After staging, the build makes a release tree relocatable and checks it.

BUILDSYS-26 Every shared library that the tree needs and that is not a system library is copied into the tree.

BUILDSYS-27 The binaries find those libraries relative to their own location.

BUILDSYS-28 The check fails, and prints `NOT relocatable`, on each of these:

a. A dependency that does not resolve.

b. A wrong search path.

c. A symlink that dangles outside `sysroot/`.

d. On Linux, when a glibc floor is set, a binary that needs a newer glibc.


BUILDSYS-29 A tree for another operating system is not processed on this host.

BUILDSYS-30 On macOS, `build_llvm.py` stages the shared libraries of LLVM into the tree that `--out` names. It refuses the tree of the compiler in use.

A locally built macOS tree bundles the libc++ of Homebrew. It needs a macOS at least as new as that of the host that built it.

### 3.3 The LLVM fork and its build

#### 3.3.1 The fork of llvm-project

The toolchain links a fork of llvm-project, which is the submodule `Lib/llvm-runtimes`.

#### 3.3.2 Native build

BUILDSYS-31 The script `Scripts/build_llvm.py` configures and builds the fork with CMake and Ninja, and stages its libraries into the build tree.

BUILDSYS-32 A build runs this script first unless `--no-prebuild` is given.

### 3.4 Release packaging

BUILDSYS-33 The command `Scripts/package_release.py <triple>...` archives each release tree and writes a `SHA256SUMS` file.

BUILDSYS-34 The archive is `kairo-<version>-<triple>.tar.xz` for Linux and the systems of the Berkeley Software Distribution, and `kairo-<version>-<triple>.zip` for Windows and macOS.

BUILDSYS-35 An archive holds these parts:

a. The directories `bin/` and `lib/`.

b. The sysroot generator, with its input tree under `share/kairo/`.

c. In `sysroot/`, only the prebuilt sysroots of the host itself.


BUILDSYS-36 The tool `ksys` builds the sysroot of every other target on first use (see KS-BLD-0005).

BUILDSYS-37 The installer `Scripts/install-release` verifies the signature of `SHA256SUMS` when `minisign` is present. A release with no valid signature installs nothing, unless `KAIRO_VERSION` pins a release older than 0.3.5. Without `minisign`, the installer reports that the signature is not checked.

BUILDSYS-38 The command `Scripts/uninstall-release` removes the trees that the installer made, the links into them, and the cache once no release is left in the prefix. It leaves every other file.

BUILDSYS-39 A release build writes fixed names in place of the paths of the source trees, and packaging refuses a program that holds a path of the build machine.
