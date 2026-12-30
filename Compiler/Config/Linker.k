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
    DEFAULT_STACK_SIZE,
    DEFAULT_WASM_INITIAL_MEMORY,
    DEFAULT_WASM_STACK_SIZE,
}
import Command::ParsedArgs::ParsedArgs
import Config::Frontend::EmitKinds
import Config::Target::{
    ObjectFormat,
    TargetOptions,
}

/// Linker behaviour, ELF/Mach-O/PE/WASM platform flags, and embedded
/// target settings.
///
/// All linking, platform-specific, and bare-metal flags live here so
/// CompilerInvocation can pass this directly to kld without the linker
/// driver having to pick through unrelated option structs.
pub class LinkerOptions {
    /// # output shape and inputs

    pub var lib_dirs:        [string] ///< -L (repeatable)
    pub var link_libs:       [string] ///< -l [static:|dynamic:]name (repeatable)
    pub var shared:          bool     = false ///< --shared, or --dll
    pub var static_link:     bool     = false ///< --static
    pub var no_entry:        bool     = false ///< --no-entry: no crt, no -e
    pub var freestanding:    bool     = false ///< --freestanding: no OS; the start code may be the os layer's
    pub var no_crt:          bool     = false ///< --no-crt
    pub var no_default_libs: bool     = false ///< --no-default-libs
    pub var entry:           string   = "main" ///< ELF entry only when there is no crt
    pub var entry_set:       bool     = false ///< --entry given: no default start code (CompilerInstance::_runtime_sources)
    pub var no_def_entry:    bool     = false ///< --no-default-entry (kcc): the default entry is not named to the linker (ld_entry)
    pub var cache_dir:       string   = "" ///< --cache-dir: where objects go
    pub var save_temps:      bool     = false ///< keep the object dir after linking
    pub var compile_only:    bool     = false ///< -c, -S, or an --emit set that does not link (EmitKinds::links)
    pub var emit_scope:      string   = "graph" ///< --emit-scope: graph | inputs
    pub var print_scope:     u8       = 0 ///< 1 --print-ir-no-deps, 2 --print-ir-imports-only (prints_subset)
    pub var kairo_lib:       bool     = false ///< --kairo-lib: link the cached builtin/std/runtime
    pub var print_ld_args:   bool     = false ///< print the link line instead of linking
    pub var strip:           bool     = false
    pub var strip_debug:     bool     = false
    pub var icf:             bool     = false
    pub var icf_mode:        string   = "safe"
    pub var rtlib:           string   = "" ///< "" = the sysroot's choice, else host detection
    pub var unwindlib:       string   = "" ///< "" = follows rtlib / the sysroot
    pub var heaplib:         string   = "" ///< --heaplib: "" = kairo with Kairo code in the link, else libc
    /// The sanitizers the objects were instrumented for, by runtime name
    /// ("address", "thread"): each one's compiler-rt runtime is linked.
    pub var sanitizers:            [string]
    pub var sanitizer_runtime_dir: string   = "" ///< --sanitizer-runtime-dir: "" = the resource dir
    pub var f_pie:                 i32      = -1 ///< -1 unset: on for Linux executables

    /// # general linking

    pub var linker_script:  string   = ""
    pub var image:          string   = "" ///< --image: flat | boot-sector | multiboot2 | virt; the link generates the script (ImageScript)
    pub var image_base:     string   = "" ///< --image-base: where a flat image is loaded
    pub var tls_bounds:     bool     = false ///< set by the driver: the ELF link names the TLS template's bounds (ImageScript::tls_bounds)
    pub var tls_block:      bool     = false ///< set by the driver: the ELF link reserves the main thread's TLS block (ImageScript::tls_block)
    pub var flat16:         bool     = false ///< set by the driver: 16-bit code with the builtin library, in the layout of --image=flat (names_layout)
    pub var version_script: string   = ""
    pub var map_file:       string   = ""
    pub var build_id:       string   = "fast"
    pub var hash_style:     string   = "gnu"
    pub var dynamic_linker: string   = ""
    pub var emulation:      string   = ""
    pub var compress_debug: string   = "none"
    pub var rpath:          [string] ///< --rpath (repeatable)
    pub var rpath_link:     [string] ///< --rpath-link (repeatable)
    pub var ld_flags:       [string] ///< --ld-flags (repeatable)
    pub var export_dynamic: bool     = false
    pub var now:            bool     = false ///< --now: -z now where the link would not say it
    pub var z_noexecstack:  bool     = false

    /// # ELF/Linux feature toggles

    pub var f_relro:        i32 = -1
    pub var f_eh_frame_hdr: i32 = -1
    pub var f_gc_sections:  i32 = -1

    /// # macOS / Darwin

    pub var macos_version_min: string   = ""
    pub var ios_version_min:   string   = ""
    pub var macos_sdk:         string   = ""
    pub var install_name:      string   = ""
    pub var rpath_origin:      string   = ""
    pub var force_load:        [string]      ///< --force-load (repeatable)
    pub var headerpad:         i32      = 0
    pub var f_dead_strip:      i32      = -1
    pub var f_bitcode:         i32      = -1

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
    pub var stack_size_set:    bool   = false ///< --stack-size given (0 then asks for the linker's own default)
    pub var heap_size:         i32    = 0
    pub var f_high_entropy_va: i32    = -1
    pub var f_dynamicbase:     i32    = -1
    pub var f_nxcompat:        i32    = -1
    pub var f_guard_cf:        i32    = -1
    pub var f_tsaware:         i32    = -1

    /// # WASM / WASI

    pub var wasm_exec_model:         string   = "command"
    pub var wasi_version:            string   = "preview1"
    pub var wasm_export:             [string] ///< --wasm-export (repeatable)
    pub var wasm_import_memory:      bool     = false
    pub var wasm_export_memory:      bool     = false
    pub var wasm_max_memory:         i32      = 0
    pub var wasm_initial_memory:     i32      = DEFAULT_WASM_INITIAL_MEMORY
    pub var wasm_stack_size:         i32      = DEFAULT_WASM_STACK_SIZE
    pub var wasm_initial_memory_set: bool     = false ///< given on the command line; the 65536 default is not a request
    pub var wasm_stack_size_set:     bool     = false ///< same: wasm-ld sizes memory from the data when unasked
    pub var wasi:                    bool     = false
    pub var f_wasm_bulk_memory:      i32      = -1
    pub var f_wasm_threads:          i32      = -1
    pub var f_wasm_tail_calls:       i32      = -1
    pub var f_wasm_simd:             i32      = -1
    pub var f_wasm_sign_ext:         i32      = -1
    pub var f_wasm_reference_types:  i32      = -1
    pub var f_wasm_exceptions:       i32      = -1

    /// # embedded / bare metal

    pub var no_stack_check:   bool = false
    pub var fixed_stack_size: i32  = 0

    /// The stack the toolchain fixes for the main thread, in bytes, when
    /// --stack-size does not: 8 MiB on a hosted ELF, PE and Mach-O target,
    /// 1 MiB on wasm32. 0 where the image or the firmware gives the stack
    /// (a bare ELF, UEFI), which has no constant.
    pub static fn default_stack_size(t: *TargetOptions) -> i32 {
        if t->object_format_kind == ObjectFormat::Wasm {
            return DEFAULT_WASM_STACK_SIZE
        }

        if !t->has_os {
            return 0
        }

        return DEFAULT_STACK_SIZE
    }

    /// The stack size the program is built for, the value of the driver's
    /// __KAIRO_STACK_SIZE__: --wasm-stack-size on wasm, else --stack-size,
    /// else default_stack_size. 0 when there is none.
    pub fn stack_budget(const self, t: *TargetOptions) -> i32 {
        if t->object_format_kind == ObjectFormat::Wasm && self.wasm_stack_size_set {
            return self.wasm_stack_size
        }

        if self.stack_size > 0 {
            return self.stack_size
        }

        return LinkerOptions::default_stack_size(t)
    }

    /// A runtime array's cap, the most bytes one takes on the stack: 256
    /// KiB, or a quarter of a stack below 1 MiB the build knows. `budget`
    /// is stack_budget's value, 0 for none. The fit check the compiler
    /// writes and the cold path in rt/stack_limit.c both test it.
    pub static fn rta_cap(budget: u64) -> u64 {
        if budget > 0 && budget < ((1 as u64) << 20) {
            return budget / 4
        }

        return (256 as u64) << 10
    }

    /// The room a runtime array leaves below it: 64 KiB, or an eighth of a
    /// stack below 1 MiB. Only the cold path reads it.
    pub static fn rta_margin(budget: u64) -> u64 {
        if budget > 0 && budget < ((1 as u64) << 20) {
            return budget / 8
        }

        return (64 as u64) << 10
    }

    /// What the link reserves for the main thread's stack, in bytes; 0 asks
    /// for no flag. stack_budget, except that --stack-size=0 is the linker's
    /// own default, and Mach-O gets no flag unless --stack-size gives one: the
    /// default is raised at start-up, and -stack_size would make every later
    /// setrlimit(RLIMIT_STACK) fail.
    pub fn stack_link_size(const self, t: *TargetOptions) -> i32 {
        if t->object_format_kind == ObjectFormat::MachO {
            return self.stack_size
        }

        if self.stack_size_set
            && self.stack_size == 0
            && !(t->object_format_kind == ObjectFormat::Wasm && self.wasm_stack_size_set) {
            return 0
        }

        return self.stack_budget(t)
    }

    /// --emit-scope=inputs: objects for the command line's own Kairo files
    /// only. What they import, builtin, std and the runtime come from
    /// separate runs or the toolchain's library (kairo_lib), as with clang -c.
    /// --print-ir-no-deps and --print-ir-imports-only emit this way too.
    pub fn inputs_only(self) -> bool {
        return self.emit_scope == "inputs" || self.print_scope != 0
    }

    /// The link writes an object for a later link and no program. Only the
    /// linker's own word asks for one (--ld-flags, kcc's -Wl,).
    pub fn relocatable(self) -> bool {
        return "-r" in self.ld_flags
            || "-relocatable" in self.ld_flags
            || "--relocatable" in self.ld_flags
    }

    /// Whether the command line says how the output is laid out, or asks for
    /// no program: --image, a linker script, or a linker word that places a
    /// section or picks the format. A word lld may read as a script, a plain
    /// file name or a response file, counts as one
    pub fn names_layout(self) -> bool {
        if !self.image.is_empty() || !self.linker_script.is_empty() {
            return true
        }

        if self.shared || self.no_entry || self.relocatable() {
            return true
        }

        for const *f in self.ld_flags {
            if !f->starts_with("-") {
                return true
            }

            for const *w in [
                "T",
                "dT",
                "script",
                "default-script",
                "section-start",
                "image-base",
                "oformat",
                "shared",
                "Bshareable",
            ] {
                if f->starts_with("-" + *w) || f->starts_with("--" + *w) {
                    return true
                }
            }
        }

        return false
    }

    /// clang's -nodefaultlibs: the link takes no libc, C++ library, unwinder
    /// or compiler-rt builtins.
    pub fn no_libs(self) -> bool {
        return self.no_default_libs
    }

    /// The link takes neither startup objects nor default libraries
    /// (-nostdlib), so nothing is read from the sysroot and a sysroot that
    /// holds no runtime is no error.
    pub fn no_sysroot_files(self) -> bool {
        return self.no_crt && self.no_libs()
    }

    /// --freestanding takes from the sysroot only what the build asks for, so
    /// an MSVC root that lacks libc++, the CRT or the Windows SDK libraries is
    /// no error: the link names the libraries and the linker finds them where
    /// the environment keeps them. A library named with -l is still required.
    pub fn msvc_libs_optional(self) -> bool {
        return self.freestanding
    }

    /// The symbol an ELF or Mach-O link names with -e, "" for none. The
    /// default entry (main) is not named when kcc asked for clang's -nostdlib
    /// link (no_def_entry): clang passes no -e there, so ld's own default
    /// (_start, _main) is the entry. A --entry, and an entry the driver chose
    /// (UEFI, the os layer's start code), are always named.
    pub fn ld_entry(self) -> string {
        if self.no_def_entry && !self.entry_set && !self.freestanding && self.entry == "main" {
            return ""
        }

        return self.entry.copy()
    }

    /// inputs_only, plus each input's direct imports: --print-ir-imports-only.
    pub fn emits_direct_imports(self) -> bool {
        return self.print_scope == 2
    }

    /// The run emits only what it prints (print_scope). Those objects are
    /// not a program, so it links nothing and -o is not written; codegen
    /// still sees the link the command line asks for, so a printed unit's
    /// text equals its text under plain --print-ir.
    pub fn prints_subset(self) -> bool {
        return self.print_scope != 0
    }

    /// `emit` is the frontend's EmitKinds, so the two cannot read one
    /// --emit spelling two ways; `optimized` is CodeGenOptions' resolved
    /// level above 0 (-O and --profile, resolved there once); `gc_default`
    /// is its gc_sections_by_default(), what -fgc-sections is when unsaid.
    static fn from_args(@inout args: ParsedArgs,
                        const emit:  EmitKinds,
                        optimized:   bool,
                        gc_default:  bool) -> LinkerOptions {
        var o = LinkerOptions()

        /// ## output shape and inputs
        for s in *args.get_list("lib-dirs") {
            o.lib_dirs.push(s.copy())
        }

        for s in *args.get_list("link-libs") {
            o.link_libs.push(s.copy())
        }

        o.shared      = args.get_bool("shared") || args.get_bool("dll")
        o.static_link = args.get_bool("static")
        o.no_entry    = args.get_bool("no-entry")
        // A UEFI image has no C runtime start files and links no host C
        // library; it is otherwise an ordinary program.
        var uefi = TargetOptions::triple_is_uefi(args.get_string("target"))
        o.freestanding = args.get_bool("freestanding")
        // --freestanding implies neither: a target with no OS drops them
        // itself (here, _bare_metal_defaults), and on an OS they go only
        // when the bare flags say so
        o.no_crt          = args.get_bool("no-crt") || uefi
        o.no_default_libs = args.get_bool("no-default-libs") || uefi
        o.entry           = args.get_string("entry")
        o.entry_set       = args.is_set("entry")
        o.no_def_entry    = args.get_bool("no-default-entry")
        // Firmware calls the image's entry with (image, system_table): the os
        // root's start code, which keeps both and calls the program's efi_main
        // (uefi_main.c's, which calls main, when the program has none).
        // Under --freestanding the program's own function, unless the
        // driver links start code that calls it (CompilerInstance::_link).
        if !args.is_set("entry") && uefi {
            o.entry = if (o.freestanding) => ("efi_main") else => "os_uefi_start"
        }

        o.cache_dir  = args.get_string("cache-dir")
        o.save_temps = args.get_bool("save-temps")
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
        if args.get_bool("print-ir-imports-only") {
            o.print_scope = 2 as u8
        } else if args.get_bool("print-ir-no-deps") {
            o.print_scope = 1 as u8
        }

        if args.get_feature("sanitize-address") == 1 {
            o.sanitizers.push("address")
        }

        if args.get_feature("sanitize-thread") == 1 {
            o.sanitizers.push("thread")
        }

        o.sanitizer_runtime_dir = args.get_string("sanitizer-runtime-dir")

        /// ## general linking
        o.linker_script  = args.get_string("linker-script")
        o.image          = args.get_string("image")
        o.image_base     = args.get_string("image-base")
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
            o.rpath.push(s.copy())
        }

        for s in *args.get_list("rpath-link") {
            o.rpath_link.push(s.copy())
        }

        for s in *args.get_list("ld-flags") {
            o.ld_flags.push(s.copy())
        }

        /// ## ELF/Linux feature toggles
        o.f_relro        = args.get_feature("relro")
        o.f_eh_frame_hdr = args.get_feature("eh-frame-hdr")
        o.f_gc_sections  = args.get_feature("gc-sections")
        // Resolved here, so every flavor and the Kairo objects' section
        // split (CompilerInvocation::splits_kairo_sections) read one value.
        // Shared links are included: lld keeps every exported symbol as a
        // root (ELF dynsym, Mach-O exports, COFF dllexport / .def).
        if o.f_gc_sections == -1 && gc_default {
            o.f_gc_sections = 1
        }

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
            o.force_load.push(s.copy())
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
        o.stack_size_set    = args.is_set("stack-size")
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
            o.wasm_export.push(s.copy())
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
