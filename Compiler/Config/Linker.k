/// --- The Kairo Project ------------------------------ Config/Linker.k --- ///
///
///   LinkerOptions: linker, platform and embedded target settings.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import Command::FlagRegistry::{
    DEFAULT_WASM_INITIAL_MEMORY,
    DEFAULT_WASM_STACK_SIZE,
}
import Command::ParsedArgs::ParsedArgs
import Config::Frontend::EmitKinds

/// Linker behaviour, ELF/Mach-O/PE/WASM platform flags, and embedded
/// target settings.
///
/// All linking, platform-specific, and bare-metal flags live here so
/// CompilerInvocation can pass this directly to kld without the linker
/// driver having to pick through unrelated option structs.
pub class LinkerOptions {
    /// # output shape and inputs

    pub var lib_dirs:        cxx::std::vector<string> ///< -L (repeatable)
    pub var link_libs:       cxx::std::vector<string> ///< -l [static:|dynamic:]name (repeatable)
    pub var shared:          bool                     = false ///< --shared, or --dll
    pub var static_link:     bool                     = false ///< --static
    pub var no_entry:        bool                     = false ///< --no-entry: no crt, no -e
    pub var freestanding:    bool                     = false ///< implies no_crt and no_default_libs
    pub var no_crt:          bool                     = false ///< --no-crt
    pub var no_default_libs: bool                     = false ///< --no-default-libs
    pub var entry:           string                   = "main" ///< ELF entry only when there is no crt
    pub var cache_dir:       string                   = "" ///< --cache-dir: where objects go
    pub var save_temps:      bool                     = false ///< keep the object dir after linking
    pub var compile_only:    bool                     = false ///< -c, -S, or an --emit set that does not link (EmitKinds::links)
    pub var emit_scope:      string                   = "graph" ///< --emit-scope: graph | inputs
    pub var kairo_lib:       bool                     = false ///< --kairo-lib: link the cached builtin/std/runtime
    pub var print_ld_args:   bool                     = false ///< print the link line instead of linking
    pub var strip:           bool                     = false
    pub var strip_debug:     bool                     = false
    pub var icf:             bool                     = false
    pub var icf_mode:        string                   = "safe"
    pub var rtlib:           string                   = "" ///< "" = the sysroot's choice, else host detection
    pub var unwindlib:       string                   = "" ///< "" = follows rtlib / the sysroot
    pub var heaplib:         string                   = "" ///< --heaplib: "" = kairo with Kairo code in the link, else libc
    /// The sanitizers the objects were instrumented for, by runtime name
    /// ("address", "thread"): each one's compiler-rt runtime is linked.
    pub var sanitizers:            cxx::std::vector<string>
    pub var sanitizer_runtime_dir: string                   = "" ///< --sanitizer-runtime-dir: "" = the resource dir
    pub var f_pie:                 i32                      = -1 ///< -1 unset: on for Linux executables

    /// # general linking

    pub var linker_script:  string                   = ""
    pub var version_script: string                   = ""
    pub var map_file:       string                   = ""
    pub var build_id:       string                   = "fast"
    pub var hash_style:     string                   = "gnu"
    pub var dynamic_linker: string                   = ""
    pub var emulation:      string                   = ""
    pub var compress_debug: string                   = "none"
    pub var rpath:          cxx::std::vector<string>          ///< --rpath (repeatable)
    pub var rpath_link:     cxx::std::vector<string>          ///< --rpath-link (repeatable)
    pub var ld_flags:       cxx::std::vector<string>          ///< --ld-flags (repeatable)
    pub var export_dynamic: bool                     = false
    pub var now:            bool                     = false  ///< -z now (full RELRO)
    pub var z_noexecstack:  bool                     = false

    /// # ELF/Linux feature toggles

    pub var f_relro:        i32 = -1
    pub var f_eh_frame_hdr: i32 = -1
    pub var f_gc_sections:  i32 = -1

    /// # macOS / Darwin

    pub var macos_version_min: string                   = ""
    pub var ios_version_min:   string                   = ""
    pub var macos_sdk:         string                   = ""
    pub var install_name:      string                   = ""
    pub var rpath_origin:      string                   = ""
    pub var force_load:        cxx::std::vector<string>      ///< --force-load (repeatable)
    pub var headerpad:         i32                      = 0
    pub var f_dead_strip:      i32                      = -1
    pub var f_bitcode:         i32                      = -1

    /// # Windows / PE-COFF

    pub var subsystem:         string = "console"
    pub var subsystem_set:     bool   = false ///< --subsystem given: unset leaves lld to infer it from main/WinMain
    pub var pdb:               string = ""
    pub var def:               string = ""
    pub var implib:            string = ""
    pub var manifest_file:     string = ""
    pub var manifest:          bool   = false
    pub var kill_at:           bool   = false
    pub var stack_size:        i32    = 0
    pub var heap_size:         i32    = 0
    pub var f_high_entropy_va: i32    = -1
    pub var f_dynamicbase:     i32    = -1
    pub var f_nxcompat:        i32    = -1
    pub var f_guard_cf:        i32    = -1
    pub var f_tsaware:         i32    = -1

    /// # WASM / WASI

    pub var wasm_exec_model:         string                   = "command"
    pub var wasi_version:            string                   = "preview1"
    pub var wasm_export:             cxx::std::vector<string> ///< --wasm-export (repeatable)
    pub var wasm_import_memory:      bool                     = false
    pub var wasm_export_memory:      bool                     = false
    pub var wasm_max_memory:         i32                      = 0
    pub var wasm_initial_memory:     i32                      = DEFAULT_WASM_INITIAL_MEMORY
    pub var wasm_stack_size:         i32                      = DEFAULT_WASM_STACK_SIZE
    pub var wasm_initial_memory_set: bool                     = false ///< given on the command line; the 65536 default is not a request
    pub var wasm_stack_size_set:     bool                     = false ///< same: wasm-ld sizes memory from the data when unasked
    pub var wasi:                    bool                     = false
    pub var f_wasm_bulk_memory:      i32                      = -1
    pub var f_wasm_threads:          i32                      = -1
    pub var f_wasm_tail_calls:       i32                      = -1
    pub var f_wasm_simd:             i32                      = -1
    pub var f_wasm_sign_ext:         i32                      = -1
    pub var f_wasm_reference_types:  i32                      = -1
    pub var f_wasm_exceptions:       i32                      = -1

    /// # embedded / bare metal

    pub var no_stack_check:   bool = false
    pub var fixed_stack_size: i32  = 0

    /// --emit-scope=inputs: objects for the command line's own Kairo files
    /// only. What they import, builtin, std and the runtime come from
    /// separate runs or the toolchain's library (kairo_lib), as with clang -c.
    pub fn inputs_only(self) -> bool {
        return self.emit_scope == "inputs"
    }

    /// `emit` is the frontend's EmitKinds, so the two cannot read one
    /// --emit spelling two ways; `optimized` is CodeGenOptions' resolved
    /// level above 0 (-O and --profile, resolved there once).
    static fn from_args(@inout args: ParsedArgs,
                        const emit:  EmitKinds,
                        optimized:   bool) -> LinkerOptions {
        var o = LinkerOptions()

        /// ## output shape and inputs
        for s in *args.get_list("lib-dirs") {
            o.lib_dirs.push_back(s.copy())
        }

        for s in *args.get_list("link-libs") {
            o.link_libs.push_back(s.copy())
        }

        o.shared          = args.get_bool("shared") || args.get_bool("dll")
        o.static_link     = args.get_bool("static")
        o.no_entry        = args.get_bool("no-entry")
        o.freestanding    = args.get_bool("freestanding")
        o.no_crt          = args.get_bool("no-crt") || o.freestanding
        o.no_default_libs = args.get_bool("no-default-libs") || o.freestanding
        o.entry           = args.get_string("entry")
        o.cache_dir       = args.get_string("cache-dir")
        o.save_temps      = args.get_bool("save-temps")
        // -S stops at assembly even beside an explicit --emit
        // (`--emit=obj -S`), as -c stops at objects.
        o.compile_only = args.get_bool("compile-only")
            || args.get_bool("emit-asm")
            || !emit.links(!args.get_string("output").is_empty())
        o.emit_scope    = args.get_string("emit-scope")
        o.kairo_lib     = args.get_bool("kairo-lib")
        o.print_ld_args = args.get_bool("print-ld-args")
        o.strip         = args.get_bool("strip")
        o.strip_debug   = args.get_bool("strip-debug")
        // Safe ICF by default in an optimized build: the objects carry an
        // address-significance table (-faddrsig, ClangBackend), so lld folds
        // only functions whose address is never compared. Off at -O0, where
        // merged functions would confuse a debugger. --no-icf opts out.
        // wasm-ld has no identical code folding, and its flavor rejects a request for it, so
        // the optimised-build default skips wasm targets; an explicit --icf still reaches the
        // flavor and gets its error.
        var wasm = args.get_string("target").starts_with("wasm")
        o.icf = args.get_bool("icf") || optimized && !wasm && !args.get_bool("no-icf")
        o.icf_mode  = args.get_string("icf-mode")
        o.rtlib     = args.get_string("rtlib")
        o.unwindlib = args.get_string("unwindlib")
        o.heaplib   = args.get_string("heaplib")
        o.f_pie     = args.get_feature("pie")
        if args.get_feature("sanitize-address") == 1 {
            o.sanitizers.push_back("address")
        }

        if args.get_feature("sanitize-thread") == 1 {
            o.sanitizers.push_back("thread")
        }

        o.sanitizer_runtime_dir = args.get_string("sanitizer-runtime-dir")

        /// ## general linking
        o.linker_script  = args.get_string("linker-script")
        o.version_script = args.get_string("version-script")
        o.map_file       = args.get_string("map-file")
        o.build_id       = args.get_string("build-id")
        o.hash_style     = args.get_string("hash-style")
        o.dynamic_linker = args.get_string("dynamic-linker")
        o.emulation      = args.get_string("emulation")
        o.compress_debug = args.get_string("compress-debug")
        o.export_dynamic = args.get_bool("export-dynamic")
        o.now            = args.get_bool("now")
        o.z_noexecstack  = args.get_bool("z-noexecstack")
        for s in *args.get_list("rpath") {
            o.rpath.push_back(s.copy())
        }

        for s in *args.get_list("rpath-link") {
            o.rpath_link.push_back(s.copy())
        }

        for s in *args.get_list("ld-flags") {
            o.ld_flags.push_back(s.copy())
        }

        /// ## ELF/Linux feature toggles
        o.f_relro        = args.get_feature("relro")
        o.f_eh_frame_hdr = args.get_feature("eh-frame-hdr")
        o.f_gc_sections  = args.get_feature("gc-sections")

        /// ## macOS / Darwin
        o.macos_version_min = args.get_string("macos-version-min")
        o.ios_version_min   = args.get_string("ios-version-min")
        o.macos_sdk         = args.get_string("macos-sdk")
        o.install_name      = args.get_string("install-name")
        o.rpath_origin      = args.get_string("rpath-origin")
        o.headerpad         = args.get_i32("headerpad")
        o.f_dead_strip      = args.get_feature("dead-strip")
        o.f_bitcode         = args.get_feature("bitcode")
        for s in *args.get_list("force-load") {
            o.force_load.push_back(s.copy())
        }

        /// ## Windows / PE-COFF
        o.subsystem         = args.get_string("subsystem")
        o.subsystem_set     = args.is_set("subsystem")
        o.pdb               = args.get_string("pdb")
        o.def               = args.get_string("def")
        o.implib            = args.get_string("implib")
        o.manifest          = args.get_bool("manifest")
        o.manifest_file     = args.get_string("manifest-file")
        o.kill_at           = args.get_bool("kill-at")
        o.stack_size        = args.get_i32("stack-size")
        o.heap_size         = args.get_i32("heap-size")
        o.f_high_entropy_va = args.get_feature("high-entropy-va")
        o.f_dynamicbase     = args.get_feature("dynamicbase")
        o.f_nxcompat        = args.get_feature("nxcompat")
        o.f_guard_cf        = args.get_feature("guard-cf")
        o.f_tsaware         = args.get_feature("tsaware")

        /// ## WASM / WASI
        o.wasm_exec_model         = args.get_string("wasm-exec-model")
        o.wasi_version            = args.get_string("wasi-version")
        o.wasm_import_memory      = args.get_bool("wasm-import-memory")
        o.wasm_export_memory      = args.get_bool("wasm-export-memory")
        o.wasm_max_memory         = args.get_i32("wasm-max-memory")
        o.wasm_initial_memory     = args.get_i32("wasm-initial-memory")
        o.wasm_stack_size         = args.get_i32("wasm-stack-size")
        o.wasm_initial_memory_set = args.is_set("wasm-initial-memory")
        o.wasm_stack_size_set     = args.is_set("wasm-stack-size")
        o.wasi                    = args.get_bool("wasi")
        for s in *args.get_list("wasm-export") {
            o.wasm_export.push_back(s.copy())
        }

        o.f_wasm_bulk_memory     = args.get_feature("wasm-bulk-memory")
        o.f_wasm_threads         = args.get_feature("wasm-threads")
        o.f_wasm_tail_calls      = args.get_feature("wasm-tail-calls")
        o.f_wasm_simd            = args.get_feature("wasm-simd")
        o.f_wasm_sign_ext        = args.get_feature("wasm-sign-ext")
        o.f_wasm_reference_types = args.get_feature("wasm-reference-types")
        o.f_wasm_exceptions      = args.get_feature("wasm-exceptions")

        /// ## embedded / bare metal
        o.no_stack_check   = args.get_bool("no-stack-check")
        o.fixed_stack_size = args.get_i32("fixed-stack-size")

        return o
    }
}
