/// --- The Kairo Project ---------------------- Config/ResourceLayout.k --- ///
///
///   ResourceLayout: the toolchain's directory layout, spelled once (the
///   subdirectories of <prefix>, of <prefix>/lib and of a resource
///   directory), and the one answer to "is this file in std?".
///
///   The layout words name directories, not modules: `builtin/` and `std/`
///   share their spelling with the module roots (AST/LangItems.k
///   builtin_root_name, std_root_spelling) by design, and are kept apart so
///   a rename of either is one edit. Linker/API/Toolchain.k derives the
///   prefix on its own (the Linker does not import Config).
///
///   The std test was copied into five passes (VisibilityFacts, SemaDump,
///   FlagGates, ParamPassInference, PanicEffectChecking), each deciding
///   whether a TU is library code the user cannot edit, and only the first
///   resolved symlinks: a std file named through a link was library code to
///   the visibility rule and the user's code to the flag gates, so
///   all five must ask is_std_file.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Config::Invocation::CompilerInvocation
import Support::FileIO::Path::Path

pub class ResourceLayout {
    /// # <prefix>/...

    /// <prefix>/lib: the clang resource dirs, builtin and std (staged tree).
    pub static fn lib_subdir() -> string {
        return "lib"
    }

    /// <prefix>/lib/clang/<version>.
    pub static fn clang_subdir() -> string {
        return "clang"
    }

    /// <prefix>/sysroot/<target>: the bundled sysroots.
    pub static fn sysroot_subdir() -> string {
        return "sysroot"
    }

    /// <prefix>/scripts: the SDK sysroot scripts.
    pub static fn scripts_subdir() -> string {
        return "scripts"
    }

    /// # <prefix>/lib/... or <resource-dir>/...

    pub static fn builtin_subdir() -> string {
        return "builtin"
    }

    pub static fn std_subdir() -> string {
        return "std"
    }

    /// # <runtime root>/... (the builtin root's parent: Lib/ in the tree)

    pub static fn rt_subdir() -> string {
        return "rt"
    }

    pub static fn mimalloc_src_subdir() -> string {
        return "rt/mimalloc/src"
    }

    pub static fn mimalloc_include_subdir() -> string {
        return "rt/mimalloc/include"
    }

    /// The stem of the runtime's heap source (rt/mimalloc.c) and object.
    pub static fn rt_heap_stem() -> string {
        return "mimalloc"
    }

    /// Defined on the heap source's compile under --heaplib=libc: mimalloc
    /// then leaves malloc and operator new to the C and C++ libraries.
    pub static fn rt_libc_heap_macro() -> string {
        return "KAIRO_RT_LIBC_HEAP"
    }

    /// # builtin

    /// the builtin root the import resolver loads the prelude from:
    /// --builtins-dir, else <resource-dir>/builtin; "" with neither.
    /// As spelled: the caller makes it absolute if it needs to.
    pub static fn builtin_root_of(ci: *CompilerInvocation) -> string {
        if ci == &null {
            return ""
        }

        var root = ci->pp.builtins_dir.copy()
        if root.is_empty() && !ci->target.resource_dir.is_empty() {
            root = ci->target.resource_dir.copy() + "/" + ResourceLayout::builtin_subdir()
        }

        return root
    }

    /// # std

    /// the std root the library tests compare against: --std-dir,
    /// else <resource-dir>/std; "" with neither.
    pub static fn std_root_of(ci: *CompilerInvocation) -> string {
        if ci == &null {
            return ""
        }

        var root = ci->pp.std_dir.copy()
        if root.is_empty() && !ci->target.resource_dir.is_empty() {
            root = ci->target.resource_dir.copy() + "/" + ResourceLayout::std_subdir()
        }

        return root
    }

    /// `file` is under `root`: as spelled, or once both are resolved (a
    /// library file reached through a symlinked tree). False for "".
    priv static fn _is_under_root(const root: string, const file: string) -> bool {
        if root.is_empty() {
            return false
        }

        var spelled = root.copy()
        if !spelled.ends_with("/") {
            spelled += "/"
        }

        if file.starts_with(spelled) {
            return true
        }

        var real_root = Path::real_path_of(root.copy())
        if !real_root.ends_with("/") {
            real_root += "/"
        }

        return Path::real_path_of(file.copy()).starts_with(real_root)
    }

    /// `file` is in std (under std_root_of).
    pub static fn is_std_file(ci: *CompilerInvocation, const file: string) -> bool {
        return ResourceLayout::_is_under_root(
            ResourceLayout::std_root_of(ci),
            file,
        )
    }

    /// `file` is in builtin (under builtin_root_of). Answers before the
    /// driver marks the builtin fids, which happens after preprocessing.
    pub static fn is_builtin_file(ci: *CompilerInvocation, const file: string) -> bool {
        return ResourceLayout::_is_under_root(
            ResourceLayout::builtin_root_of(ci),
            file,
        )
    }
}
