/// --- The Kairo Project ------------------------ Config/Preprocessor.k --- ///
///
///   PreprocessorOptions: defines, forced includes and expansion limits.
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
    DEFAULT_MACRO_TRACE_DEPTH,
    DEFAULT_MAX_FILE_SIZE_MB,
    DEFAULT_MAX_IMPORT_DEPTH,
    DEFAULT_MAX_MACRO_BACKTRACE,
    DEFAULT_MAX_MACRO_DEPTH,
    DEFAULT_MAX_MACRO_EXPANSIONS,
    DEFAULT_MAX_TOKEN_COUNT,
}
import Command::ParsedArgs::ParsedArgs
import Config::LibraryRoots::{
    LibraryRootGate,
    library_roots,
}
import Support::Ascii::copy_strings

/// Configuration passed directly into PreProcessor and MacroExpander.
///
/// Contains all tunable limits (macro depth, expansion budget, etc.) and
/// debug flags so the preprocessor never reads raw flag keys.
pub class PreprocessorOptions {
    /// # CLI defines: each entry is "NAME" or "NAME=VALUE"

    pub var defines: [string] ///< -D flags
    /// # forced includes prepended before every source file

    pub var force_includes: [string] ///< --force-include
    /// Some file of the program sets the global allocator, so every Kairo
    /// file is compiled with __KAIRO_GLOBAL_ALLOCATOR_SET__ defined (the
    /// builtin's Global goes through the kairo_global_* symbols). From
    /// --global-allocator-set or a -D naming the macro; the driver also sets
    /// it when a file it reaches writes `@global_allocator` or a linked
    /// object's ABI note says its file did
    /// (CompilerInstance::_settle_global_allocator). EmitIR records its
    /// absence in each object's ABI note.
    pub var global_allocator_set: bool = false
    /// The handlers some file of the program defines, one bit per
    /// HandlerKind (`1 << kind`): every Kairo file is compiled with that
    /// kind's macro defined (LowerTargets::handler_set_macro), and the
    /// builtin library then calls the program's handler. From a -D naming
    /// the macro, and set by the driver when a file it reaches writes the
    /// attribute or, for the crash and signal handlers, a linked object
    /// defines the handler (CompilerInstance::_settle_global_allocator).
    pub var handlers_set: u8 = 0
    /// The driver read the program's files for `handlers_set`: a handler
    /// that is in a file and not in the set was not counted (it stands
    /// inside an `eval if`), which AttributeCheck reports. False where
    /// nothing read them (a language server), and nothing is reported.
    pub var handlers_scanned: bool = false
    /// # import / module limits

    pub var max_import_depth: i32 = DEFAULT_MAX_IMPORT_DEPTH ///< --cmax-import-depth
    /// -fimport-cycles / -fno-import-cycles: -1 unset (= on), 0 off, 1 on.
    /// On, an import cycle compiles with a warning; off, it is an error.
    pub var import_cycles: i32 = -1
    /// # source limits

    pub var max_file_size_mb: i32 = DEFAULT_MAX_FILE_SIZE_MB ///< --cmax-file-size-mb
    pub var max_token_count:  i32 = DEFAULT_MAX_TOKEN_COUNT  ///< --cmax-token-count; 0 = unlimited
    // max-string-length is a lexer concern (string literal length), not a PP one;
    // no LexerOptions plumbing exists yet, so there's no flag for it here.
    /// # macro system limits

    pub var max_depth:      i32 = DEFAULT_MAX_MACRO_DEPTH ///< --cmax-macro-depth
    pub var max_expansions: i32 = DEFAULT_MAX_MACRO_EXPANSIONS ///< --cmax-macro-expansions; 0 = unlimited
    pub var max_backtrace:  i32 = DEFAULT_MAX_MACRO_BACKTRACE ///< --cmax-macro-backtrace
    pub var trace_depth:    i32 = DEFAULT_MACRO_TRACE_DEPTH ///< --cmacro-trace-depth; 0 = unlimited
    /// # prelude

    pub var prelude_path: string = ""    ///< --prelude
    pub var no_builtins:  bool   = false ///< --no-builtins
    /// Where each of the toolchain's libraries lives: one directory per row
    /// of library_roots(), in row order, from the row's flag (--builtins-dir,
    /// --std-dir, ...) or from root discovery. A value no flags were read
    /// into has fewer entries than the table: read through root_dir, write
    /// through set_root_dir. An empty entry means `<resource-dir>/<row's subdir>`;
    /// with neither the library has no root, and for builtin the lang items
    /// stay unbound. Read by the DRIVER (it registers the search roots); the
    /// PP never needs it, because the prelude resolves by module NAME through
    /// the builtin root rather than by path. The std root is NAMED
    /// `kairo::std` (identity, namespace) and SPELLED `std` (what source
    /// imports). Nothing but builtin is pulled in implicitly.
    pub var root_dirs: [string]
    /// --no-stdlib: no std root. Distinct from --no-builtins: builtin
    /// DECLARES the lang items sema needs, std only extends them, so a
    /// TU can drop std and keep builtin.
    pub var no_stdlib: bool = false ///< --no-stdlib
    pub var no_syslib: bool = false ///< --no-syslib
    pub var no_oslib:  bool = false ///< --no-oslib
    /// # debug / trace

    pub var macro_debug_filter: string = ""    ///< --macro-debug-filter
    pub var macro_debug:        bool   = false ///< --macro-debug
    /// # trivia

    /// Keep AtComment in the token stream (--preserve-comments). Off by
    /// default: comments reach the AST as annotations and the AST printer
    /// renders them, so a file's own comment header shows up as nodes on the
    /// next declaration. Tooling that wants the trivia asks for it.
    pub var preserve_comments: bool = false ///< --preserve-comments
    // macro origin tracking (TkMacroExpand + MacroExpansionInfo chain, so
    // diagnostics can point at the invocation site as well as the definition)
    // is unconditional, not a toggle: PPWalker::_wrap_origin always runs.

    /// The directory of row `row` of library_roots(), or "".
    pub fn root_dir(const self, row: usize) -> string {
        if row >= self.root_dirs.size() {
            return ""
        }

        return self.root_dirs[row].copy()
    }

    pub fn set_root_dir(self, row: usize, const dir: string) {
        while self.root_dirs.size() <= row {
            self.root_dirs.push("")
        }

        self.root_dirs[row] = dir.copy()
    }

    /// The flags took the layer `gate` out of the build.
    pub fn removes(const self, gate: LibraryRootGate) -> bool {
        if gate == LibraryRootGate::Builtins {
            return self.no_builtins
        }

        if gate == LibraryRootGate::Stdlib {
            return self.no_stdlib
        }

        if gate == LibraryRootGate::Syslib {
            return self.no_syslib
        }

        return self.no_oslib
    }

    /// Root discovery looks for a copy of row `row` when no flag names one.
    pub fn searches_root(const self, row: usize) -> bool {
        return !self.removes((*library_roots())[row].gate)
    }

    /// Row `row` gets a root when a directory is known for it. A builtin
    /// root given by its flag is registered under --no-builtins too.
    pub fn registers_root(const self, row: usize) -> bool {
        var gate = (*library_roots())[row].gate
        return gate == LibraryRootGate::Builtins || !self.removes(gate)
    }

    /// A copy of every field; the strings and string vectors are not
    /// copyable by assignment.
    pub fn copy(const self) -> PreprocessorOptions {
        var o = PreprocessorOptions()
        o.defines              = copy_strings(self.defines)
        o.force_includes       = copy_strings(self.force_includes)
        o.global_allocator_set = self.global_allocator_set
        o.handlers_set         = self.handlers_set
        o.handlers_scanned     = self.handlers_scanned
        o.max_import_depth     = self.max_import_depth
        o.import_cycles        = self.import_cycles
        o.max_file_size_mb     = self.max_file_size_mb
        o.max_token_count      = self.max_token_count
        o.max_depth            = self.max_depth
        o.max_expansions       = self.max_expansions
        o.max_backtrace        = self.max_backtrace
        o.trace_depth          = self.trace_depth
        o.prelude_path         = self.prelude_path.copy()
        o.no_builtins          = self.no_builtins
        o.root_dirs            = copy_strings(self.root_dirs)
        o.no_stdlib            = self.no_stdlib
        o.no_syslib            = self.no_syslib
        o.no_oslib             = self.no_oslib
        o.macro_debug_filter   = self.macro_debug_filter.copy()
        o.macro_debug          = self.macro_debug
        o.preserve_comments    = self.preserve_comments
        return o
    }

    static fn from_args(@inout args: ParsedArgs) -> PreprocessorOptions {
        var o = PreprocessorOptions()
        o.max_depth          = args.get_cfg_i32("max-macro-depth")
        o.max_expansions     = args.get_cfg_i32("max-macro-expansions")
        o.max_backtrace      = args.get_cfg_i32("max-macro-backtrace")
        o.trace_depth        = args.get_cfg_i32("macro-trace-depth")
        o.max_import_depth   = args.get_cfg_i32("max-import-depth")
        o.import_cycles      = args.get_feature("import-cycles")
        o.max_file_size_mb   = args.get_cfg_i32("max-file-size-mb")
        o.max_token_count    = args.get_cfg_i32("max-token-count")
        o.macro_debug        = args.get_bool("macro-debug")
        o.preserve_comments  = args.get_bool("preserve-comments")
        o.macro_debug_filter = args.get_string("macro-debug-filter")
        o.prelude_path       = args.get_string("prelude")
        // --freestanding takes no library out: the target's os layer
        // supplies what an OS would (start code, heap, crash output)
        o.no_builtins = args.get_bool("no-builtins")
        o.no_stdlib   = args.get_bool("no-stdlib")
        o.no_syslib   = args.get_bool("no-syslib")
        o.no_oslib    = args.get_bool("no-oslib")
        for var i: usize = 0; i < library_roots()->size(); ++i {
            o.set_root_dir(i, args.get_string((*library_roots())[i].flag))
        }

        for *s in *args.get_list("define") {
            o.defines.push(s->copy())
        }

        for *s in *args.get_list("force-include") {
            o.force_includes.push(s->copy())
        }

        o.global_allocator_set = args.get_bool("global-allocator-set")
        return o
    }
}
