/// --- The Kairo Project ---------------------- Config/ResourceLayout.k --- ///
///
///   ResourceLayout: the toolchain's directory layout, spelled once (the
///   subdirectories of <prefix>, of <prefix>/lib and of a resource
///   directory), and the one answer to "is this file in std?".
///
///   The layout words name directories, not modules. A library's directory
///   (`builtin/`, `std/`) shares its spelling with its module root by
///   design; the two are separate columns of Config/LibraryRoots.k, so a
///   rename of either is one edit. Linker/API/Toolchain.k derives the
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
import Config::LibraryRoots::{
    BUILTIN_ROOT,
    STD_ROOT,
    library_roots,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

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
    ///
    /// The libraries' own directories are the `subdir` column of
    /// library_roots().

    /// # <runtime root>/... (the builtin root's parent: Lib/ in the tree)

    pub static fn rt_subdir() -> string {
        return "rt"
    }

    /// compiler-rt's builtins sources (lib/builtins of the runtimes tree)
    /// the runtime of an x86 target with no OS compiles: the integer and
    /// floating-point helpers the backend calls (64- and 128-bit division,
    /// conversions, f16 and bf16). Plain arithmetic, no C library.
    pub static fn bare_builtins_sources() -> [string] {
        return [
            "ashldi3.c",     "ashrdi3.c",     "lshrdi3.c",     "muldi3.c",      "divdi3.c",
            "moddi3.c",      "udivdi3.c",     "umoddi3.c",     "divmoddi4.c",   "udivmoddi4.c",
            "mulodi4.c",     "mulosi4.c",     "cmpdi2.c",      "ucmpdi2.c",     "ashlti3.c",
            "ashrti3.c",     "lshrti3.c",     "multi3.c",      "divti3.c",      "modti3.c",
            "udivti3.c",     "umodti3.c",     "divmodti4.c",   "udivmodti4.c",  "muloti4.c",
            "cmpti2.c",      "ucmpti2.c",     "clzsi2.c",      "clzdi2.c",      "clzti2.c",
            "ctzsi2.c",      "ctzdi2.c",      "ctzti2.c",      "popcountsi2.c", "popcountdi2.c",
            "popcountti2.c", "bswapsi2.c",    "bswapdi2.c",    "fixdfdi.c",     "fixsfdi.c",
            "fixunsdfdi.c",  "fixunssfdi.c",  "floatdidf.c",   "floatdisf.c",   "floatundidf.c",
            "floatundisf.c", "fixdfti.c",     "fixsfti.c",     "fixunsdfti.c",  "fixunssfti.c",
            "floattidf.c",   "floattisf.c",   "floatuntidf.c", "floatuntisf.c", "truncsfbf2.c",
            "truncdfbf2.c",  "extendbfsf2.c", "extendhfsf2.c", "truncsfhf2.c",  "truncdfhf2.c",
        ]
    }

    /// What f128 calls: its arithmetic, comparison and conversions. The C
    /// library's toolchain brings them where there is an OS; every target
    /// without one takes them from here. The two `xf` files are f80's.
    pub static fn quad_float_sources() -> [string] {
        return [
            "addtf3.c",      "subtf3.c",      "multf3.c",      "divtf3.c",      "comparetf2.c",
            "extendhftf2.c", "extendsftf2.c", "extenddftf2.c", "extendxftf2.c", "trunctfhf2.c",
            "trunctfbf2.c",  "trunctfsf2.c",  "trunctfdf2.c",  "trunctfxf2.c",  "fixtfsi.c",
            "fixtfdi.c",     "fixtfti.c",     "fixunstfsi.c",  "fixunstfdi.c",  "fixunstfti.c",
            "floatsitf.c",   "floatditf.c",   "floattitf.c",   "floatunsitf.c", "floatunditf.c",
            "floatuntitf.c",
        ]
    }

    /// Whether `name`, a bare_builtins_sources() or quad_float_sources()
    /// entry, compiles only with SSE2 where floats are hard: the bf16
    /// conversions use a type x86 has only with it, and on x86-64 (`x86_64`)
    /// an f16, an f128 and a conversion's f32 or f64 result travel in an SSE
    /// register. Without SSE2 no code can call one of them either.
    pub static fn bare_builtin_needs_sse2(const name: string, x86_64: bool) -> bool {
        return "bf" in name
            || (x86_64 && ("hf" in name || name.starts_with("float") || "tf" in name))
    }

    /// What the runtime of a CompilerInvocation::soft_float compile takes
    /// beside bare_builtins_sources(): f32 and f64 arithmetic, comparison and
    /// the conversions between them and with 32-bit integers.
    pub static fn soft_float_sources() -> [string] {
        return [
            "adddf3.c",      "addsf3.c",      "subdf3.c",      "subsf3.c",     "muldf3.c",
            "mulsf3.c",      "divdf3.c",      "divsf3.c",      "negdf2.c",     "negsf2.c",
            "comparedf2.c",  "comparesf2.c",  "extendsfdf2.c", "truncdfsf2.c", "fixdfsi.c",
            "fixsfsi.c",     "fixunsdfsi.c",  "fixunssfsi.c",  "floatsidf.c",  "floatsisf.c",
            "floatunsidf.c", "floatunsisf.c", "fp_mode.c",
        ]
    }

    /// The builtins sources under a runtimes tree (Lib/llvm-runtimes,
    /// share/kairo/runtimes).
    pub static fn builtins_src_subdir() -> string {
        return "compiler-rt/lib/builtins"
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

    /// The argument record of a hosted program (os root's
    /// include/start_hosted.cc): the source's name and its object's stem.
    pub static fn start_record_source() -> string {
        return "start_hosted.cc"
    }

    pub static fn start_record_stem() -> string {
        return "start_hosted"
    }

    /// The runtime sources every tier compiles and a link joins lazily
    /// (CompilerInstance::_runtime_sources), each rt/<stem>.c and in need of
    /// no C library: a runtime array's stack slot, hooks and cold path
    pub static fn stack_limit_stem() -> string {
        return "stack_limit"
    }

    /// the failure paths of the inserted checks
    pub static fn check_fail_stem() -> string {
        return "check_fail"
    }

    /// and the panic site tables.
    pub static fn panic_sites_stem() -> string {
        return "panic_sites"
    }

    pub static fn every_tier(stem: string) -> bool {
        return stem == ResourceLayout::stack_limit_stem()
            || stem == ResourceLayout::check_fail_stem()
            || stem == ResourceLayout::panic_sites_stem()
    }

    /// The object the runtime source rt/<stem>.c compiles to under the
    /// object directory `dir`. The builtin library's objects sit at their
    /// module paths beside kairo/, so one with a runtime stem
    /// (builtin/errors/crash.o) is told from it by its directory.
    pub static fn rt_object(dir: string, stem: string) -> string {
        return dir + "/kairo/" + stem + ".o"
    }

    /// rt/crash.c, whose constructor installs the fault handlers of a program
    /// with a `@handler(signal)`, and the C symbol only that file of the
    /// hosted runtime defines. All Kairo code that can fail calls into the
    /// file, so a shared library with a runtime in it defines the symbol.
    pub static fn crash_stem() -> string {
        return "crash"
    }

    pub static fn crash_symbol() -> string {
        return "kairo_rt_signal"
    }

    /// Defined on the heap source's compile under --heaplib=libc: mimalloc
    /// then leaves malloc and operator new to the C and C++ libraries.
    pub static fn rt_libc_heap_macro() -> string {
        return "KAIRO_RT_LIBC_HEAP"
    }

    /// # the libraries

    /// The directory of row `row` of library_roots(): the one its flag or
    /// root discovery gave, else <resource-dir>/<subdir>; "" with neither.
    /// As spelled: the caller makes it absolute if it needs to.
    pub static fn root_of(ci: *CompilerInvocation, row: usize) -> string {
        if is_null_addr(ci) {
            return ""
        }

        var root = ci->pp.root_dir(row)
        if root.is_empty() && !ci->target.resource_dir.is_empty() {
            root = ci->target.resource_dir.copy() + "/" + (*library_roots())[row].subdir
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

    /// `file` is in std: the library whose lang items a std TU binds.
    pub static fn is_std_file(ci: *CompilerInvocation, const file: string) -> bool {
        return ResourceLayout::_is_under_root(
            ResourceLayout::root_of(ci, STD_ROOT),
            file,
        )
    }

    /// `file` is in builtin. Answers before the driver marks the builtin
    /// fids, which happens after preprocessing.
    pub static fn is_builtin_file(ci: *CompilerInvocation, const file: string) -> bool {
        return ResourceLayout::_is_under_root(
            ResourceLayout::root_of(ci, BUILTIN_ROOT),
            file,
        )
    }

    /// The directory of the runtime: rt/ beside the builtin root as it is
    /// spelled, which may itself be a link into another tree. "" with no root
    priv static fn _runtime_dir(ci: *CompilerInvocation) -> string {
        var root = ResourceLayout::root_of(ci, BUILTIN_ROOT)
        if root.ends_with("/") {
            root = root[0..root.size() - 1].copy()
        }

        if root.is_empty() {
            return ""
        }

        return Path::join_str(
            Path::parent_of(root),
            ResourceLayout::rt_subdir(),
        )
    }

    /// `file` is one of the runtime's
    pub static fn is_runtime_file(ci: *CompilerInvocation, const file: string) -> bool {
        return ResourceLayout::_is_under_root(
            ResourceLayout::_runtime_dir(ci),
            file,
        )
    }

    /// Where the files the user cannot edit lie, the runtime's included: for
    /// is_under_any, in code that has no invocation
    pub static fn library_dirs(ci: *CompilerInvocation) -> [string] {
        var out: [string]
        for var row: usize = 0; row < library_roots()->size(); ++row {
            out.push(ResourceLayout::root_of(ci, row))
        }

        out.push(ResourceLayout::_runtime_dir(ci))
        return out
    }

    pub static fn is_under_any(const dirs: [string], const file: string) -> bool {
        for const *d in dirs {
            if ResourceLayout::_is_under_root(*d, file) {
                return true
            }
        }

        return false
    }

    /// `file` is in one of the toolchain's libraries: code the user cannot
    /// edit, whichever row holds it.
    pub static fn is_library_file(ci: *CompilerInvocation, const file: string) -> bool {
        for var row: usize = 0; row < library_roots()->size(); ++row {
            if ResourceLayout::_is_under_root(
                ResourceLayout::root_of(ci, row),
                file,
            ) {
                return true
            }
        }

        return false
    }
}
