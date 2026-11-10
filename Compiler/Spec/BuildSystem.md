# Build system

How the toolchain is built, staged into a tree that runs with no root flags, and packaged. Building from source as a user is described in `BUILD.md` at the root of the repository. Targets and CPU floors are specified in [Portability.md](Portability.md#targets), and why the repository builds itself in [SelfHosting.md](SelfHosting.md).

## build.py

`build.py` is the build of the toolchain. The toolchain is Kairo source, and a released compiler, the seed, builds it ([SelfHosting.md](SelfHosting.md)). The seed is the compiler that `--kairo` names, else `$KAIRO_SEED`, else the newest staged compiler. The first build also builds LLVM ([LLVM](#llvm)), which needs CMake and Ninja.

```bash
python3 build.py --release kairo kcc   # seed, then staging, then release
python3 build.py --debug kairo kcc     # the debug profile
```

The tree is compiled against its own builtin and standard libraries, not against those of the seed. `--lib-dir DIR` names another library root. `--out` names the output tree; an output whose `bin/` holds the compiler that is doing the build is refused.

`--print-jobs` prints the compile jobs and the link that a build would run, and builds nothing. `--print-command` prints the exact `kairo` command line of each tool and stops before compiling it.

### Targets

| Target | What it is |
|---|---|
| `kairo` | the compiler driver |
| `kcc` | the driver that takes a clang command line |
| `kld` | the linker driver |
| `kfmt` | the formatter |
| `ksys` | the sysroot generator |
| `kals` | the language server |
| `kunit` | the runner of the tests inside modules; not staged |

These six tools, without `kunit`, are the toolchain that a release ships. Building any of them stages the tree ([Staged trees](#staged-trees)).

### Pipeline

- `--debug`: the release compiler builds the tools into `build/<triple>/debug`.
- Release, the default: the seed builds `kairo` alone into a staging tree, and the staging compiler builds the toolchain into `build/<triple>/release`. On Linux the release tree is that of the static musl triple, which still runs on the host. A failure at any step restores the previous release tree and exits with a nonzero status.
- `--target T`, for a target that this host cannot run: the release compiler of the host builds `build/T/release` directly, with no staging step.

### Toolchain linkage

| Host | LLVM linkage |
|---|---|
| Linux, macOS | shared: one copy of the LLVM and clang libraries in `lib/`, and thin binaries |
| Windows | static |
| every cross target | static |

### Cross targets

`--target T` builds a tree for another target on this host. Its LLVM is built for that target by `Scripts/cross_llvm.py`, the linkage is static, and the tree and the LLVM that it links share the CPU floor of the target ([Portability.md](Portability.md#target-cpu)).

## LLVM

The toolchain links a fork of llvm-project, the submodule `Lib/llvm-runtimes`.

### Native build

`Scripts/build_llvm.py` configures and builds the fork with CMake and Ninja, and stages its libraries into the build tree. A build runs it first unless `--no-prebuild` is given.

## Release packaging

`Scripts/package_release.py <triple>...` archives each release tree as `kairo-<version>-<triple>.tar.xz` (Linux, BSD) or `.zip` (Windows, macOS), with a `SHA256SUMS` file. An archive holds `bin/` and `lib/`, the sysroot generator with its input tree under `share/kairo/`, and in `sysroot/` only the prebuilt sysroots of the host itself. The sysroot of every other target is built by `ksys` on first use ([SysRoot.md](SysRoot.md)).
