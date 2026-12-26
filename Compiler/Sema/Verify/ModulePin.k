/// --- The Kairo Project ---------------------- Sema/Verify/ModulePin.k --- ///
///
/// Verify that a bare `module a::b` declaration (a pin) sits where
/// it means something.
///
///   \detail
///     In a module.k the pin names its directory as library `a::b`; in any
///     other file it is the file's module path, which several files may
///     share (Compiler/Spec/Imports.md#module-pinning). The resolver reads
///     it from the file itself, before any parse (SearchRoot.k
///     read_module_pin), and only from its FIRST declaration; this pass
///     checks the parsed pin is that one (pin_counts), and that a file
///     inside a library pins a path under the library's name (the
///     resolver's foreign_pin_library), and a file in no library none
///     under the compiler's own (claimed_pin_error).
///
///   Phase: VERIFY (pre-N)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::TranslationUnit::TranslationUnit
import Diagnostic::Registry::DiagID
import Resolution::SearchRoot::{
    pin_names_library,
    read_module_pin_bytes,
}
import Sema::SemaContext::SemaContext
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

pub class ModulePinCheck {
    pub var sc: *SemaContext

    fn ModulePinCheck(self, sc: *SemaContext) {
        self.sc = sc
    }

    /// whether `tu` is a module.k, whose pin names its directory as a
    /// library. Asked of the resolver's own rule, so the two can never
    /// disagree about which file a pin names a library in.
    static fn in_module_k(tu: *TranslationUnit) -> bool {
        if is_null_addr(tu->ctx) || is_null_addr(tu->ctx->sm) {
            return false
        }

        return pin_names_library(tu->ctx->sm->get_filename(tu->fid))
    }

    /// whether `tu`'s pin is the one the resolver reads: the parser
    /// accepts a pin at ANY top-level position, but the resolver takes
    /// only the file's FIRST declaration (read_module_pin), before any
    /// parse.
    ///
    /// Answered by running that very scanner over the file, not by
    /// re-deriving its rule from the tree: the PP has already
    /// removed the imports a pin may follow, and a second copy of
    /// "what counts as first" is how the two came to disagree. A pin
    /// after `import y` or a `fn` was accepted here and ignored there:
    /// the directory kept its folder name with nothing said.
    static fn pin_counts(tu: *TranslationUnit) -> bool {
        if tu->pin_segments.size() == 0 {
            return true
        }

        if is_null_addr(tu->ctx) || is_null_addr(tu->ctx->sm) {
            return true
        }

        // The bytes the parse read (an editor's unsaved buffer, or the
        // disk's), not the file by name.
        var buf? = tu->ctx->sm->get_buffer(tu->fid)
        if buf == null || !buf.is_valid() {
            return true
        }

        var read = read_module_pin_bytes(buf.data(), buf.size())
        if read.size() != tu->pin_segments.size() {
            return false
        }

        for var i: usize = 0; i < read.size(); ++i {
            if read[i] != tu->ctx->get_spelling(*tu->pin_segments.get(i)) {
                return false
            }
        }

        return true
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->pin_segments.size() == 0 {
            return
        }

        var in_mod = ModulePinCheck::in_module_k(tu)

        // A second pin: the parser kept the first, and the second would
        // otherwise vanish. Placeholder code, as below.
        if tu->pin_extra_range.is_valid() {
            var what = if (in_mod) => ("a file names at most one library, with its first declaration")
                       else => "a file has one module path, from its first declaration"
            var x = self.sc->diag->report(
                DiagID::R064E,
                tu->pin_extra_range.start,
                "a second bare `module` declaration; " + what,
            )

            x.first(tu->pin_extra_range, "second pin")
            x.note(tu->pin_range.start, "the first pin is here")
            x.remove(tu->pin_extra_range, "remove the second pin")
            x.emit()
        }

        var pname = ""
        for var i: usize = 0; i < tu->pin_segments.size(); ++i {
            if i > 0 {
                pname += "::"
            }

            pname += tu->ctx->get_spelling(*tu->pin_segments.get(i))
        }

        // Placeholder code: no real code covers where a declaration may
        // appear by file (verified against Resolution.diag.toml).
        if !ModulePinCheck::pin_counts(tu) {
            var why = if (in_mod) => (f"`module {pname}` is not the first declaration of this module.k, so it does not name the directory; a library's name is read from the first declaration only")
                      else => f"`module {pname}` is not the first declaration of this file, so it is not the file's module path; a pin is read from the first declaration only"
            var m = self.sc->diag->report(
                DiagID::R064E,
                tu->pin_range.start,
                why,
            )

            m.first(tu->pin_range, "not the first declaration")
            m.note("move it above every import and declaration in the file")
            m.emit()
            return
        }

        if in_mod || is_null_addr(tu->ctx) || is_null_addr(tu->ctx->sm) {
            return
        }

        var *res? = tu->ctx->resolver
        if res == &null {
            return
        }

        // Inside a library a file's module path is under the library's
        // name; a pin elsewhere would put the file in another library's
        // namespace.
        var file = Path(tu->ctx->sm->get_filename(tu->fid))
        var lib  = res->foreign_pin_library(file)
        if lib.size() == 0 {
            var why = res->claimed_pin_error(file)
            if !why.is_empty() {
                self.sc->diag->report(DiagID::R064E, tu->pin_range.start, why).first(
                    tu->pin_range,
                )->emit()
            }

            return
        }

        var lname = ""
        for var i: usize = 0; i < lib.size(); ++i {
            if i > 0 {
                lname += "::"
            }

            lname += lib[i]
        }

        var b = self.sc->diag->report(
            DiagID::R064E,
            tu->pin_range.start,
            f"`module {pname}` is not under library '{lname}', which holds this file; inside a library a file pins a path that starts with the library's name",
        )

        b.first(tu->pin_range, f"not under '{lname}'")
        b.insert(
            tu->pin_segments.get(0)->range.start,
            lname.copy() + "::",
            f"pin it under '{lname}'",
        )

        b.emit()
    }
}
