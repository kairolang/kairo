/// --- The Kairo Project ------------------------------- API/EnvNames.k --- ///
///
///   EnvNames: the environment variables the compiler and the linker read,
///   spelled once, and cache_root(), the toolchain's cache directory that
///   both derive from them.
///
///   One table because three parties must agree on each name: the reader,
///   the incremental record (Driver/ModuleRecords.k keys the run on the
///   variables that can change it, by these names), and the docs. One
///   copy of the cache-root chain serves the driver and the sysroot cache;
///   two copies could drift and split the runtime objects and the sysroot
///   cache across two roots. Debug switches read in one
///   file stay beside their reader.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import API::FS::LinkFS

pub class EnvNames {
    /// # The cache root, in the order cache_root() tries them

    pub static fn kairo_cache_dir() -> string {
        return "KAIRO_CACHE_DIR"
    }

    /// Set (and not "0"): every persistent cache and precompiled library is
    /// bypassed for reads and writes. `--no-cache` sets it for the process
    /// so child tools inherit it (see no_cache()).
    pub static fn kairo_no_cache() -> string {
        return "KAIRO_NO_CACHE"
    }

    /// The object cache's store on its own, ahead of the cache root and
    /// behind --cache-dir (CompilerInstance::object_store_dir). The library,
    /// runtime and LTO caches stay under the cache root.
    pub static fn kairo_object_store() -> string {
        return "KAIRO_OBJECT_STORE"
    }

    pub static fn xdg_cache_home() -> string {
        return "XDG_CACHE_HOME"
    }

    pub static fn home() -> string {
        return "HOME"
    }

    /// Windows, where HOME is usually unset.
    pub static fn local_app_data() -> string {
        return "LOCALAPPDATA"
    }

    /// # Sysroots

    /// The sysroot cache, ahead of <cache root>/sysroot (Sysroot/Cache.k).
    pub static fn kairo_sysroot_cache() -> string {
        return "KAIRO_SYSROOT_CACHE"
    }

    /// The share tree ksys builds sysroots from (Sysroot/Share.k).
    pub static fn kairo_sysroot_share() -> string {
        return "KAIRO_SYSROOT_SHARE"
    }

    /// The wasm-component-ld a WASI preview 2 link runs, ahead of the one
    /// beside the toolchain and PATH (Toolchain::component_linker).
    pub static fn wasm_component_ld() -> string {
        return "KAIRO_WASM_COMPONENT_LD"
    }

    /// Apple SDKs (Toolchain::find_sdk).
    pub static fn sdkroot() -> string {
        return "SDKROOT"
    }

    pub static fn developer_dir() -> string {
        return "DEVELOPER_DIR"
    }

    /// MSVC: an xwin splat and the msvc cache (Sysroot/Sdk.k), and the
    /// LIB / INCLUDE a developer prompt sets.
    pub static fn xwin() -> string {
        return "XWIN"
    }

    pub static fn msvc_cache() -> string {
        return "MSVC_CACHE"
    }

    pub static fn lib() -> string {
        return "LIB"
    }

    pub static fn include() -> string {
        return "INCLUDE"
    }

    /// # Host header and library search (--native / --host)

    /// Directory read in place of / for the host's system include and
    /// library dirs, so a test can stand up another distro's layout.
    pub static fn kairo_host_root() -> string {
        return "KAIRO_HOST_ROOT"
    }

    pub static fn nix_cflags_compile() -> string {
        return "NIX_CFLAGS_COMPILE"
    }

    /// Link only: a hit links again, so it is not keyed.
    pub static fn nix_ldflags() -> string {
        return "NIX_LDFLAGS"
    }

    /// Link only, as NIX_LDFLAGS.
    pub static fn library_path() -> string {
        return "LIBRARY_PATH"
    }

    pub static fn pkg_config_sysroot_dir() -> string {
        return "PKG_CONFIG_SYSROOT_DIR"
    }

    pub static fn pkg_config_libdir() -> string {
        return "PKG_CONFIG_LIBDIR"
    }

    pub static fn cpath() -> string {
        return "CPATH"
    }

    pub static fn c_include_path() -> string {
        return "C_INCLUDE_PATH"
    }

    pub static fn cplus_include_path() -> string {
        return "CPLUS_INCLUDE_PATH"
    }

    /// Read only for C and C++ inputs (ClangJobs), which compile through
    /// their own cache: not keyed.
    pub static fn objc_include_path() -> string {
        return "OBJC_INCLUDE_PATH"
    }

    /// # Rendering

    pub static fn no_color() -> string {
        return "NO_COLOR"
    }

    /// Read by LLVM's colour detection, not by Kairo code.
    pub static fn term() -> string {
        return "TERM"
    }

    /// # Incremental Sema

    /// "1" turns --incremental-sema on.
    pub static fn kairo_incr_sema() -> string {
        return "KAIRO_INCR_SEMA"
    }

    /// The file that kfmt's one input is a copy of: kals sets it for the kfmt
    /// it runs over an editor's buffer. kfmt reads it only when it prints one
    /// file.
    pub static fn kfmt_source_path() -> string {
        return "KFMT_SOURCE_PATH"
    }

    /// Read by nothing: a keyed variable the tests set to see a miss.
    pub static fn kairo_incr_test() -> string {
        return "KAIRO_INCR_TEST"
    }

    /// Stands in for the compiler executable in the record (the tests
    /// cannot swap the binary under lit).
    pub static fn kairo_incr_test_exe() -> string {
        return "KAIRO_INCR_TEST_EXE"
    }

    /// Stands in for the compiler's version in the object cache's F (the
    /// tests have only development builds to run).
    pub static fn kairo_test_version() -> string {
        return "KAIRO_TEST_VERSION"
    }

    /// # Driver

    /// The shell's cwd, named in the error when getcwd fails because the
    /// directory was removed (CompilerInstance::apply_input_options).
    pub static fn pwd() -> string {
        return "PWD"
    }
}

/// True when caches are off: $KAIRO_NO_CACHE set to anything but "" or "0".
/// The one test every cache site asks, in the compiler and in kcc, kld and
/// ksys, which only see the environment form.
pub fn no_cache() -> bool {
    var v = LinkFS::env(EnvNames::kairo_no_cache())
    return !v.is_empty() && v != "0"
}

/// the toolchain's cache root, shared by the Kairo library, the
/// runtime and LTO objects (Driver/CompilerCache.k) and the sysroot
/// cache (Sysroot/Cache.k): $KAIRO_CACHE_DIR, else
/// $XDG_CACHE_HOME/kairo, else ~/.cache/kairo, else
/// %LOCALAPPDATA%/kairo. "" when none is set or caches are off (no_cache()):
/// nothing is cached.
pub fn cache_root() -> string {
    if no_cache() {
        return ""
    }

    var root = LinkFS::env(EnvNames::kairo_cache_dir())
    if root.is_empty() {
        var xdg = LinkFS::env(EnvNames::xdg_cache_home())
        if !xdg.is_empty() {
            root = xdg.copy() + "/kairo"
        }
    }

    if root.is_empty() {
        var home = LinkFS::env(EnvNames::home())
        if !home.is_empty() {
            root = home.copy() + "/.cache/kairo"
        }
    }

    if root.is_empty() {
        var local = LinkFS::env(EnvNames::local_app_data())
        if !local.is_empty() {
            root = local.copy() + "/kairo"
        }
    }

    // One separator. Windows hands back C:\Users\... and the library code
    // compares paths the source manager spells with '/' against ones built
    // here: a mixed C:\...\Local/kairo/... root never matched, so the
    // library's own temporary entry was recorded as a source and the cache
    // was "incomplete" on every Windows run. Windows takes '/' everywhere.
    eval if defined!(_WIN32) {
        var fwd = ""
        for c in root {
            fwd.push(if (c == '\\') => ('/') else => c)
        }

        root = fwd
    }

    // Absolute: the library cache compares the paths it builds under the
    // root with the ones the source manager spells, which are absolute, so
    // a relative KAIRO_CACHE_DIR made every library build "incomplete".
    if !root.is_empty() {
        root = LinkFS::absolute(root)
    }

    return root
}
