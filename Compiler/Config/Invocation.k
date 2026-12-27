/// --- The Kairo Project -------------------------- Config/Invocation.k --- ///
///
///   CompilerInvocation: the typed options of one compiler run.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import Command::Command::Command
import Command::FlagRegistry::register_kairo_flags
import Command::ParsedArgs::ParsedArgs
import Config::CodeGen::CodeGenOptions
import Config::Diagnostic::DiagnosticOptions
import Config::Frontend::{
    EmitKinds,
    FrontendOptions,
}
import Config::Language::LangOptions
import Config::LibraryRoots::library_roots
import Config::Linker::LinkerOptions
import Config::Preprocessor::PreprocessorOptions
import Config::Target::{
    ObjectFormat,
    TargetOptions,
}
import Diagnostic::Engine::DiagEngine
import std::c_char

/// The canonical, strongly-typed representation of one compiler run.
///
/// Built once from ParsedArgs at driver startup via from_args().  After that
/// point nothing in the pipeline reads raw string flag keys - all options are
/// accessed through the typed sub-option structs below.
///
/// All sub-option types are value types, so CompilerInvocation is copyable and
/// can be freely passed around by value or reference.
///
/// \par Construction is independent of CompilerInstance
///      from_args(argc, argv, diag) is a static factory: it owns the whole argv
///      -> options path and never touches a CompilerInstance. A programmatic
///      caller fills the fields directly and hands the result to
///      CompilerInstance(inv) instead of serialising options back into flag
///      strings for the CLI parser to re-parse. Mirrors clang's
///      CompilerInvocation::CreateFromArgs / CompilerInstance::setInvocation.
pub class CompilerInvocation {
    /// # sub-option structs (one per subsystem)

    pub var lang:     LangOptions
    pub var diag:     DiagnosticOptions
    pub var pp:       PreprocessorOptions
    pub var codegen:  CodeGenOptions
    pub var frontend: FrontendOptions
    pub var target:   TargetOptions
    pub var linker:   LinkerOptions
    /// # input files & search paths

    pub var working_dir:    string   = ""
    pub var input_encoding: string   = "utf-8"
    pub var input_files:    [string]
    /// Parallel to input_files: the -x language each was given under ("" =
    /// classify by extension). May be SHORTER than input_files on the
    /// programmatic path; input_lang() treats a missing entry as "".
    pub var input_langs:  [string]
    pub var include_dirs: [string]
    pub var ffi_includes: [string]
    pub var cxx_includes: [string]
    /// --cxx-define / --cxx-undefine as clang's `-DNAME[=VALUE]` / `-UNAME`
    /// words, in command-line order: a later word overrides an earlier one
    /// for the same name, so the two must never be split into two lists.
    pub var cxx_macros:  [string]
    pub var macro_paths: [string]

    /// # provenance

    /// the raw parsed CLI this invocation came from.
    ///
    /// Kept because a handful of flags have no typed home: --help,
    /// --version, --explain and the --print-* info queries are
    /// driver-identity questions, not compilation options.
    /// CompilerInstance answers them off this.
    ///
    ///          EMPTY on the programmatic path, and that is well-defined: every
    ///          ParsedArgs getter returns the zero value for a key it does not
    ///          hold, so an invocation built by hand answers "not asked" to all
    ///          of them.
    pub var args: ParsedArgs

    /// whether this invocation is usable.
    ///
    /// False ONLY when argv parsing failed (see from_args below). A
    /// hand-built invocation is ok by construction   there is no flag
    /// syntax to get wrong   so the default is true and a programmatic
    /// caller never has to set it.
    pub var ok: bool = true

    /// The header dirs clang searches with -I, in the order it gets them:
    /// -I (a Kairo search dir AND a clang -I, one flag as under clang), then
    /// the clang-only --ffi-include and --cxx-include. One list, so the cc1
    /// line, a C/C++ input's driver line and the `#include "x.k"` scan
    /// (_quote_dirs/_angle_dirs) can never search in different orders. All
    /// three append the runtime root (Lib) AFTER it
    /// (CompilerInstance::_backend_config, _native_words_for, _angle_dirs)
    pub fn clang_include_dirs(self) -> [string] {
        var out: [string]
        for *d in self.include_dirs {
            out.push(d->copy())
        }

        for *d in self.ffi_includes {
            out.push(d->copy())
        }

        for *d in self.cxx_includes {
            out.push(d->copy())
        }

        return out
    }

    /// Where the library's own files lie: each root as the resource layout
    /// places it, and the directory passed in its place ("" for none)
    pub fn library_dirs(self) -> [string] {
        var out: [string]
        for var row: usize = 0; row < library_roots()->size(); ++row {
            if !self.target.resource_dir.is_empty() {
                out.push(
                    self.target.resource_dir.copy() + "/" + (*library_roots())[row].subdir,
                )
            }

            out.push(self.pp.root_dir(row))
        }

        return out
    }

    /// The value of __KAIRO_STACK_SIZE__ (LowerTargets::stack_size_macro)
    /// every Kairo file sees, the library's included: the stack size the
    /// program is built for, in bytes. 0 where the macro is not defined.
    pub fn stack_size_macro_value(self) -> i32 {
        var n = self.linker.stack_budget(&self.target)
        return if n > 0 => n else => 0
    }

    /// The code uses no float register: -fsoft-float on x86, and --kernel-mode
    /// on x86-64, whose calling convention returns an f32 or f64 in an SSE
    /// register and has none. Both pass and return in integer registers,
    /// arithmetic is library calls, and no x87 instruction is emitted, so
    /// there is no f80. --kernel-mode on i686 returns floats on the x87 stack
    /// and keeps it. Every object of a program, its C and the runtime's
    /// included, must agree on this.
    pub fn soft_float(self) -> bool {
        return self._soft_float_kernel() || (self.codegen.f_soft_float == 1 && self.target.is_x86)
    }

    priv fn _soft_float_kernel(self) -> bool {
        return self.codegen.kernel_mode && self.target.is_x86_64
    }

    /// The option that made a compile soft_float, for a diagnostic.
    pub fn soft_float_option(self) -> string {
        return if (self._soft_float_kernel()) => ("--kernel-mode") else => "-fsoft-float"
    }

    /// No vector instruction may be emitted, so SSE is off on x86.
    pub fn no_vector_code(self) -> bool {
        return self.codegen.kernel_mode || self.soft_float()
    }

    /// Defined for Kairo files, C and C++ inputs and the runtime's C sources
    /// of a soft_float compile: clang predefines nothing that tells it.
    pub static fn soft_float_macro() -> string {
        return "__KAIRO_SOFT_FLOAT__"
    }

    /// x87 is the only float unit. It keeps a result at 64 bits of precision,
    /// so f32 and f64 arithmetic runs on the integer routines
    /// (EmitIR::_float_routed).
    pub fn x87_only(self) -> bool {
        return self.target.no_sse2 && !self.soft_float()
    }

    /// Whether the run ends in a link once it has a linkable input: no -c,
    /// -S or --emit stop, and no stop before codegen.
    pub fn plans_link(self) -> bool {
        return !self.linker.compile_only && !self.frontend.stops_before_codegen()
    }

    /// Kairo objects get a section per function and per variable when the
    /// link drops unreferenced sections, or it has nothing smaller than a
    /// whole object to drop. -c follows the same rule, so its objects are
    /// ready for that link. Kairo's own TUs only: a C/C++ input keeps
    /// clang's layout unless -ffunction-sections / -fdata-sections say so.
    pub fn splits_kairo_sections(self) -> bool {
        return self.linker.f_gc_sections == 1
    }

    /// Whether the link can take bitcode objects: lld's ELF port on a target
    /// with an OS and its C library. Elsewhere objects stay native: Mach-O
    /// runs initializers in link order, which LTO's output does not keep (the
    /// argument record must be first); MinGW reverses .ctors per object for
    /// the same reason; and with no C library (freestanding, UEFI, an image)
    /// the memory functions LTO's code generator calls are the os layer's,
    /// which would be bitcode themselves. WebAssembly and MSVC keep native
    /// objects too: no test links them with LTO.
    pub fn lto_supported(self) -> bool {
        return self.target.object_format_kind == ObjectFormat::Elf
            && self.target.has_os
            && !self.linker.freestanding
            && !self.linker.no_default_libs
    }

    /// The link-time optimization of this build: off, thin or full. An
    /// explicit --lto wins; otherwise thin at -O3 and full at -O4, for a
    /// run that links only, so `-O3 -c` still writes objects any linker
    /// takes. Off wherever lto_supported() is false, explicit or not. One
    /// answer for the cc1 words (FlagTranslator::codegen), the caches that
    /// key on them and the link.
    pub fn lto_mode(self) -> string {
        if !self.lto_supported() {
            return "off"
        }

        if self.codegen.lto_set {
            return self.codegen.lto.copy()
        }

        if self.codegen.opt_level < 3 || !self.plans_link() {
            return "off"
        }

        return if (self.codegen.opt_max) => ("full") else => "thin"
    }

    /// The -x language of input `i`, "" when none was given.
    pub fn input_lang(self, i: usize) -> string {
        if i < self.input_langs.size() {
            return self.input_langs[i].copy()
        }

        return ""
    }

    pub static fn from_args(@inout args: ParsedArgs) -> CompilerInvocation {
        // --emit and -S, parsed once: what the frontend writes and whether
        // the run links are two readings of the one set.
        var emit = EmitKinds::parse(
            args.get_string("emit"),
            args.get_bool("emit-asm"),
            args.is_set("emit"),
        )

        var inv = CompilerInvocation()
        inv.ok       = args.ok
        inv.lang     = LangOptions::from_args(&args)
        inv.diag     = DiagnosticOptions::from_args(&args)
        inv.pp       = PreprocessorOptions::from_args(&args)
        inv.codegen  = CodeGenOptions::from_args(&args)
        inv.frontend = FrontendOptions::from_args(&args, emit)
        inv.target   = TargetOptions::from_args(&args)
        inv.linker = LinkerOptions::from_args(
            &args,
            emit,
            inv.codegen.opt_level > 0,
            inv.codegen.gc_sections_by_default(),
        )

        for *a in args.inputs {
            inv.input_files.push(a->path.copy())
            inv.input_langs.push(a->lang.copy())
        }

        inv.working_dir    = args.get_string("working-dir")
        inv.input_encoding = args.get_string("input-encoding")

        for s in *args.get_list("include-dirs") {
            inv.include_dirs.push(s.copy())
        }

        for s in *args.get_list("ffi-include") {
            inv.ffi_includes.push(s.copy())
        }

        for s in *args.get_list("cxx-include") {
            inv.cxx_includes.push(s.copy())
        }

        for s in *args.get_list("cxx-macros") {
            inv.cxx_macros.push(s.copy())
        }

        for s in *args.get_list("macro-search-path") {
            inv.macro_paths.push(s.copy())
        }

        // Last: the arguments move into the invocation, so every read above
        // comes first.
        inv.args = args
        return inv
    }

    /// the whole argv -> options path, with no CompilerInstance in it.
    ///
    /// Defines the flag table, parses `argv` against it, and lowers
    /// the result into typed options. This is ALL of it   the driver's
    /// constructor is a caller of this function, not a second copy of
    /// it.
    ///
    /// \par Why a DiagEngine parameter rather than an error list
    ///      Flag errors are diagnostics like any other: Command reports them
    ///      through DiagCode/DiagBuilder so `-I` with no argument renders the
    ///      same way an unknown identifier does. Handing back a private string
    ///      list would fork that formatting, and the engine is not owned by the
    ///      CompilerInstance anyway   it is created before one exists and can
    ///      be created by a caller that never builds one. So the engine comes
    ///      in, and `ok` comes out for callers that want a bool.
    ///
    /// ### Parameters
    /// - `diag`: where flag errors are reported. MUST NOT be null   Command
    ///   reports through it unconditionally. A caller with no engine
    ///   of its own can stand up a throwaway DiagEngine and read the
    ///   messages back through a consumer.
    ///
    /// ### Returns
    /// the invocation. On a parse failure `ok` is false, `args` holds
    /// whatever was parsed before the error, and every typed sub-option
    /// but `target` is left at its default   the same shape the
    /// driver has always had on a bad command line. `target` is
    /// read anyway: `--version` has no inputs, which fails the parse,
    /// and still reports the --target and --sysroot it was given.
    /// The rest stay default on purpose: a read --error-format with
    /// no consumer attached for it would swallow the flag errors.
    pub static fn from_args(argc: i32,
                            argv: unsafe *(unsafe *c_char),
                            diag: *DiagEngine?) -> CompilerInvocation {
        var inv = CompilerInvocation()

        if diag == &null {
            inv.ok = false
            return inv
        }

        var *cmd = @create Command(argc, argv, unwrap!(diag))
        finally {
            @destroy cmd
        }

        register_kairo_flags(cmd)
        var parsed = cmd->parse()

        if parsed.ok {
            inv = CompilerInvocation::from_args(&parsed)
        } else {
            inv.ok     = false
            inv.target = TargetOptions::from_args(&parsed)
            inv.args   = parsed
        }

        return inv
    }
}
