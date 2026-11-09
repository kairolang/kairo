# Build system

How the toolchain is built, staged into a tree that runs with no root flags, and packaged. Building from source as a user is described in `BUILD.md` at the root of the repository. Targets and CPU floors are specified in [Portability.md](Portability.md#targets), and why the repository builds itself in [SelfHosting.md](SelfHosting.md).

## build.py

`build.py` is the build of the toolchain. The toolchain is Kairo source, and a released compiler, the seed, builds it ([SelfHosting.md](SelfHosting.md)). The seed is the compiler that `--kairo` names, else `$KAIRO_SEED`, else the newest staged compiler. The first build also builds LLVM ([LLVM](#llvm)), which needs CMake and Ninja.

```bash
python3 build.py --release kairo kcc   # seed, then staging, then release
python3 build.py --debug kairo kcc     # the debug profile
```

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

