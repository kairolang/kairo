/// --- The Kairo Project ---------------------------- Flavor/LldWords.k --- ///
///
///   The lld options more than one flavor passes. For LinkDiag, which reads
///   lld's output: every error (no limit, or the count stops matching what
///   the user sees), and no color codes in the text it parses. The MinGW
///   driver has no color option and lld-link spells the limit its own way.
///   And the ThinLTO cache
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

pub class LldWords {
    /// ld.lld, ld64.lld, wasm-ld and the MinGW driver.
    pub static fn no_error_limit() -> string {
        return "--error-limit=0"
    }

    /// lld-link's spelling of no_error_limit().
    pub static fn coff_no_error_limit() -> string {
        return "-errorlimit:0"
    }

    /// ld.lld, ld64.lld, wasm-ld (not the MinGW driver).
    pub static fn no_color() -> string {
        return "--color-diagnostics=never"
    }

    /// ld.lld and ld64.lld (`macho`): the modules a thin LTO link compiled,
    /// and a bitcode archive's, kept in `dir` for the links after it; no words
    /// for "". An entry's name is a hash of LLVM's revision, the module and the
    /// words that change its code, so another linker or input finds none.
    /// Capped so the directory cannot grow without bound; lld prunes it
    pub static fn lto_cache(const dir: string, macho: bool, @inout argv: [string]) {
        if dir.is_empty() {
            return
        }

        if macho {
            argv.push("-cache_path_lto")
            argv.push(dir.copy())
        } else {
            argv.push(f"--thinlto-cache-dir={dir}")
        }

        argv.push("--thinlto-cache-policy=cache_size_bytes=4g")
    }
}
