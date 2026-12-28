/// --- The Kairo Project ----------------- Codegen/Backend/EmitHeader.k --- ///
///
/// The module's C++ interop header: the same InterfaceEmitter over
/// a header-mode plan, into a TextSink, written to
/// `<dir>/<module path>.hh`.
///
///   Not a clang action: no PP, no PCH. It needs sema's resolved links and
///   nothing else, so it can run right after sema, per TU, and the entry
///   TU (no module path, nothing importable) never gets one.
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

import API::FS::LinkFS
import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::Context::TranslationUnit::TranslationUnit
import AST::ForeignReservedWords::{
    cxx_reserved_everywhere,
    is_cxx_keyword,
}
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
}
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    PlanMode,
}
import Codegen::Sink::TextSink::TextSink
import Codegen::Spell::Spell::Speller
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceRange::SourceRange
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Support::Ascii::{
    find,
    is_digit,
    is_ident_char,
    is_ident_start,
}
import Support::FileIO::AtomicFile::publish_bytes
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

pub class EmitCXXHeader {
    priv var _ctx:       *ASTContext
    priv var _psym:      *PreprocessorSymbolTable
    priv var _instances: *InstantiationRegistry

    /// kals' clangd bridge (--emit-headers-line-directives): `#line` before
    /// every emitted line naming the Kairo declaration it comes from, so a
    /// jump from C++ lands in the .k file; text with no Kairo counterpart
    /// sits under `#line` naming `header_name`. Off for every other
    /// caller: a user-requested header is plain C++, and kcc injects tokens
    /// that already carry Kairo locations.
    pub var line_directives: bool   = false
    pub var header_name:     string = ""

    /// --emit-headers-layout (kals' clangd bridge; implies line_directives):
    /// each declaration on the PHYSICAL line it has in the .k file, since
    /// clangd reports physical lines (TextSink::finish_layout). What the
    /// emitter invents goes to `prelude`, written beside the header as
    /// `<header>.prelude` and included from its second line by absolute
    /// path (clangd may present the header under the .k file's name, so a
    /// relative include would resolve against the wrong directory).
    pub var layout:  bool   = false
    pub var prelude: string = ""

    /// Layout only: what became of the module's doc comments
    /// (TextSink::docs_placed): on their own lines, on a forward declaration
    /// in the prelude, or dropped for want of room.
    pub var docs_placed:  usize = 0
    pub var docs_prelude: usize = 0
    pub var docs_dropped: usize = 0

    /// Layout only: out-of-line function bodies left out, their declarations
    /// holding their lines, and kept because C++ may need them
    /// (TextSink::bodies_dropped).
    pub var bodies_dropped: usize = 0
    pub var bodies_needed:  usize = 0

    /// After render() of a header in an include cycle: its declaration
    /// part, written beside it as EmitPlan::decl_unit_path, or, with
    /// line_directives, its tail, written as EmitPlan::tail_unit_path;
    /// "" otherwise.
    pub var  decl_text:     string = ""
    pub var  tail_text:     string = ""
    priv var _prelude_path: string = ""

    pub fn EmitCXXHeader(self,
                         ctx:       *ASTContext,
                         psym:      *PreprocessorSymbolTable,
                         instances: *InstantiationRegistry) {
        self._ctx       = ctx
        self._psym      = psym
        self._instances = instances
    }

    /// The header text, or "" for a TU that has none (a pathless one, which
    /// nothing can import or include by module path: Speller::is_entry_tu).
    pub fn render(self) -> string {
        var *tu? = self._ctx->tu
        self.decl_text = ""
        self.tail_text = ""
        if tu == &null || Speller::is_entry_tu(tu) {
            return ""
        }

        // An empty TU declares nothing, and header includes follow Complete
        // dependencies on declarations, so nothing could include its header.
        // Emptiness is the PREAMBLE plan's fact, the same one the driver
        // skips codegen on, but for the file of the atomic methods, which has
        // a header and no object.
        {
            var pcg = CodegenContext(
                self._ctx,
                &null,
                self._psym,
                self._instances,
            )

            var pplan = EmitPlan(&pcg, PlanMode::Preamble)
            pplan.for_header = true
            pplan.run()
            if pplan.is_empty() {
                return ""
            }
        }

        var ts = TextSink(self._ctx->sm, self._ctx->tcm)
        ts.line_mode = self.line_directives
        ts.self_path = self.header_name.copy()
        ts.layout    = self.layout && self.line_directives
        if ts.layout && (!is_null_addr(self._ctx->sm)) {
            ts.home_path = self._ctx->sm->get_filename(tu->fid)
        }

        var cg = CodegenContext(self._ctx, &ts, self._psym, self._instances)
        cg.for_cxx      = true
        cg.opts.cxx23   = false
        cg.opts.written = true

        var plan = EmitPlan(&cg, PlanMode::Header)
        plan.spell()->inline_lanes = true
        plan.run()
        cg.advance_phase(CodegenPhase::Planned)
        var ir = EmitIR(&cg)
        var ie = InterfaceEmitter(&cg, &plan)
        ie.ir = &ir // the early items (EmitPlan::early), defined in tier 1.
        ie.set_ffi_lines(self._ffi_lines(tu))
        // A header in an include cycle is two files (EmitPlan::header_cycle):
        // whichever header of the cycle a C++ TU includes first, every
        // header's bodies must follow the declarations of all it names, and
        // one guarded file per module cannot order that. With #line
        // directives the header keeps the declarations, whose lines kals'
        // bridge maps to the .k file, and the rest is its deferred tail
        // (EmitPlan::tail_unit_path); otherwise the declarations are the
        // part apart (EmitPlan::decl_unit_path).
        var self_path = plan.own_header_path()
        var group     = EmitPlan::header_cycle(self_path)
        ie.split_cycle = group != 0
        ie.cycle_tail  = group != 0 && ts.line_mode
        ie.cycle_defs  = group != 0 && !ts.layout
        // every header gets the guard: guard_macros keeps a #line header's
        // attribution and a layout header's physical lines where they are
        ie.macro_guard = true
        ie.run()
        if ie.cycle_tail {
            // The tail includes the whole header of every module the plan
            // reaches and the tail of each one of the cycle, so the bodies
            // below follow every body they may need (one already being
            // included has written them), then tier 3.
            var at = SourceRange()
            ts.begin_tail(EmitPlan::tail_unit_path(self.header_name))
            ts.directive(at, "#pragma once")
            var incs = plan.header_includes(0 as u8)
            for var i: usize = 0; i < incs.size(); ++i {
                var p = incs[i].copy()
                if EmitPlan::header_cycle(p) == group {
                    p = EmitPlan::tail_unit_path(p)
                }

                ts.directive(at, "#include \"" + p + "\"")
            }

            ie.emit_extern_instantiations()
        } else if ie.split_cycle {
            // The declaration part is what run() wrote; the header proper
            // includes it, then the whole header of every module the plan
            // reaches, so the bodies below see each one's declarations
            // (one already being included has written them), then tier 3.
            ts.brk()
            self.decl_text = ts.out.copy()
            ts.out         = ""
            var at = SourceRange()
            ts.directive(at, "#pragma once")
            ts.directive(
                at,
                "#include \"" + EmitPlan::decl_unit_path(self_path) + "\"",
            )

            var incs = plan.header_includes(0 as u8)
            for var i: usize = 0; i < incs.size(); ++i {
                ts.directive(at, "#include \"" + incs[i] + "\"")
            }

            ts.directive(at, EmitPlan::macro_guard_mark())
            ie.emit_extern_instantiations()
        }

        // The module's inline and template bodies, after every class
        // definition: C++ consumers need them for the reason Kairo importers
        // do: they are part of the interface. Out of line, so the class
        // definitions stay byte-identical to every TU's (Pipeline.md invariant 24).
        ir.emit_visible(&plan)
        // Last, so that no line of the header moves and the names it spells
        // are guarded with the rest. The bridge's headers are never compiled
        // to an object.
        if !self.line_directives {
            ir.abi_header_number(tu)
        }

        cg.advance_phase(CodegenPhase::Emitted)
        if ts.line_mode {
            ts.brk() // the last line is still buffered
        }

        if ie.cycle_tail {
            // The root, after its own declarations: every other header of
            // the cycle, then every tail.
            ts.end_tail()
            var at      = SourceRange()
            var members = EmitPlan::cycle_members(group)
            ts.directive(at, "#ifdef " + EmitPlan::cycle_root_macro(self_path))
            for var i: usize = 0; i < members.size(); ++i {
                if members[i] != self_path {
                    ie.include_cycle_header(members[i])
                }
            }

            ts.directive(
                at,
                "#include \"" + EmitPlan::tail_unit_path(self_path) + "\"",
            )

            for var i: usize = 0; i < members.size(); ++i {
                if members[i] != self_path {
                    ts.directive(
                        at,
                        "#include \"" + EmitPlan::tail_unit_path(members[i]) + "\"",
                    )
                }
            }

            ts.directive(at, "#endif")
            ts.brk()
        }

        if ts.layout {
            self.prelude = ts.finish_layout(
                "#include \"" + self._prelude_path + "\"",
            )

            self.docs_placed    = ts.docs_placed
            self.docs_prelude   = ts.docs_prelude
            self.docs_dropped   = ts.docs_dropped
            self.bodies_dropped = ts.bodies_dropped
            self.bodies_needed  = ts.bodies_needed
        }

        if ie.cycle_tail {
            self.tail_text = ts.tail_out.copy()
        }

        self.decl_text = EmitCXXHeader::guard_macros(self.decl_text, "", "")
        if ts.layout {
            // The mark is in the prelude, whose lines are free; the header's
            // are pinned to the Kairo file, so its pops follow its last line.
            var header = ts.out.copy()
            var pops   = EmitCXXHeader::guard_pops(self.prelude, header)
            self.prelude = EmitCXXHeader::guard_macros(self.prelude, header, "")
            if !pops.is_empty() {
                header = EmitCXXHeader::_drop_mark(header)
            }

            return EmitCXXHeader::guard_macros(header, "", "") + pops
        }

        return EmitCXXHeader::guard_macros(ts.out, "", ts.self_path)
    }

    /// `text` with its EmitPlan::macro_guard_mark line replaced by
    /// `#pragma push_macro("N")` and `#undef N` for every name N spelled
    /// after it (and in `extra`, the header's own text when `text` is its
    /// layout prelude), `#undef N` again after each later run of `#include`
    /// and conditional lines, and
    /// `#pragma pop_macro("N")` for each at the end; text with no mark comes
    /// back as is. A C++ file may include the header with a
    /// macro of a name the header declares or uses defined (windows.h's
    /// `Yield`, Darwin's <signal.h> `SIGINT`), or get one from the header's
    /// own includes. Kairo never expands a macro, so the header must not
    /// either. Keywords and names reserved to the implementation
    /// ([lex.name]/3) are left alone: the header's own `__KAIRO_` guards and
    /// the compiler's predefined macros are macros it means.
    /// The lines added move every line after them, so with `self_path` (a
    /// #line header's own file) each `#line` that names it is renumbered;
    /// one that names a Kairo file does not depend on the physical line.
    /// A layout prelude has no pops here: guard_pops writes them for the end
    /// of its header.
    pub static fn guard_macros(const text:      string,
                               const extra:     string,
                               const self_path: string) -> string {
        var mark = EmitPlan::macro_guard_mark() + "\n"
        var at   = find(text, mark, 0)
        if at == usize::MAX {
            return text.copy()
        }

        var body  = at + mark.size()
        var names = EmitCXXHeader::_guard_names(text, body, extra)
        var out   = text[0..at].copy()
        var undef = ""
        for *n in names {
            out += "#pragma push_macro(\"" + *n + "\")\n"
            undef += "#undef " + *n + "\n"
        }

        out += undef
        // lines written in place of the mark line
        var shift = names.size() * 2
        // an include after the mark (<exception> in the panic helpers) may
        // define a name again: undefined again where its run of directives
        // ends, no code sits inside one, and a cycle tail's #ifdef block
        // stays one block
        var again = false
        var i     = body
        while i < text.size() {
            var e    = find(text, "\n", i)
            var end  = if (e == usize::MAX) => text.size() else => e + 1
            var line = text[i..end].copy()
            if again && !EmitCXXHeader::_in_include_run(line) {
                out += undef
                shift += names.size()
                again = false
            }

            if !self_path.is_empty() && line.starts_with("#line ") {
                out += EmitCXXHeader::_shift_line_directive(
                    line,
                    self_path,
                    shift,
                )
            } else {
                out += line
            }

            if line.starts_with("#include") {
                again = true
            }

            i = end
        }

        if !out.is_empty() && out.data()[out.size() - 1] != ('\n' as u8) {
            out.push('\n' as u8)
        }

        if again {
            out += undef
        }

        if extra.is_empty() {
            out += EmitCXXHeader::_pops(names)
        }

        return out
    }

    /// The pops of the guard `prelude` opens for a layout `header`: empty
    /// when the prelude has no mark.
    pub static fn guard_pops(const prelude: string, const header: string) -> string {
        var mark = EmitPlan::macro_guard_mark() + "\n"
        var at   = find(prelude, mark, 0)
        if at == usize::MAX {
            return ""
        }

        return EmitCXXHeader::_pops(
            EmitCXXHeader::_guard_names(prelude, at + mark.size(), header),
        )
    }

    /// Whether `line` may sit between an `#include` and the `#undef`s that
    /// follow it: an include or a conditional, neither of which expands a
    /// guarded name.
    priv static fn _in_include_run(const line: string) -> bool {
        return line.starts_with("#include")
            || line.starts_with("#if")
            || line.starts_with("#el")
            || line.starts_with("#endif")
    }

    /// `text` with a leftover mark line blanked: the layout keeps the line.
    priv static fn _drop_mark(const text: string) -> string {
        var mark = EmitPlan::macro_guard_mark() + "\n"
        var at   = find(text, mark, 0)
        if at == usize::MAX {
            return text.copy()
        }

        return text[0..at].copy() + "\n" + text[at + mark.size()..].copy()
    }

    priv static fn _pops(const names: [string]) -> string {
        var out = ""
        for const *n in names {
            out += "#pragma pop_macro(\"" + *n + "\")\n"
        }

        return out
    }

    /// The names guarded: those `text` spells from `from` on and those of
    /// `extra`.
    priv static fn _guard_names(const text: string, from: usize, const extra: string) -> [string] {
        if extra.is_empty() {
            return EmitCXXHeader::_spelled_names(text, from)
        }

        return EmitCXXHeader::_spelled_names(
            text[from..].copy() + "\n" + extra,
            0,
        )
    }

    /// `line`, a `#line N "file"` directive, moved when it names `self_path`
    /// by `written` less one: the lines written in place of the one mark line.
    /// N is at least 1, so N + written - 1 never wraps.
    priv static fn _shift_line_directive(const line:      string,
                                         const self_path: string,
                                         written:         usize) -> string {
        var i: usize = 6
        var n: usize = 0
        while i < line.size() && is_digit(line.data()[i]) {
            n = n * 10 + ((line.data()[i] - ('0' as u8)) as usize)
            i += 1
        }

        var rest = line[i..].copy()
        if rest != " \"" + self_path + "\"\n" {
            return line.copy()
        }

        return f"#line {n + written - 1}" + rest
    }

    /// Every name `text` spells from byte `from` on, once, in the order first
    /// spelled, less keywords and names reserved to the implementation.
    /// Directives, comments and literals spell none: a `#if` names macros on
    /// purpose, and a literal's letters are not tokens.
    priv static fn _spelled_names(const text: string, from: usize) -> [string] {
        var names: [string]
        var seen:  {string}
        var n               = text.size()
        var i               = from
        var bol             = true
        while i < n {
            var c = text.data()[i]
            if c == ('\n' as u8) {
                bol = true
                i += 1
                continue
            }

            if c == (' ' as u8) || c == ('\t' as u8) {
                i += 1
                continue
            }

            if bol && c == ('#' as u8) {
                // continuation lines belong to the directive
                while i < n && text.data()[i] != ('\n' as u8) {
                    i += if (text.data()[i] == ('\\' as u8) && i + 1 < n) => 2 else => 1
                }

                continue
            }

            bol = false
            if c == ('/' as u8) && i + 1 < n && text.data()[i + 1] == ('/' as u8) {
                while i < n && text.data()[i] != ('\n' as u8) {
                    i += 1
                }

                continue
            }

            if c == ('/' as u8) && i + 1 < n && text.data()[i + 1] == ('*' as u8) {
                var e = find(text, "*/", i + 2)
                i = if (e == usize::MAX) => n else => e + 2
                continue
            }

            if c == ('"' as u8) || c == ('\'' as u8) {
                i = EmitCXXHeader::_past_quoted(text, i)
                continue
            }

            if is_digit(c) {
                // a pp-number: `1.5e+3f`, `0x1Fu`, `1'000`
                i += 1
                while i < n
                    && (is_ident_char(text.data()[i])
                        || text.data()[i] == ('.' as u8)
                        || text.data()[i] == ('\'' as u8)
                        || ((text.data()[i] == ('+' as u8) || text.data()[i] == ('-' as u8))
                            && (text.data()[i - 1] == ('e' as u8)
                                || text.data()[i - 1] == ('E' as u8)
                                || text.data()[i - 1] == ('p' as u8)
                                || text.data()[i - 1] == ('P' as u8)))) {
                    i += 1
                }

                continue
            }

            if !is_ident_start(c) {
                i += 1
                continue
            }

            var j = i + 1
            while j < n && is_ident_char(text.data()[j]) {
                j += 1
            }

            var w = text[i..j].copy()
            if j < n
                && (text.data()[j] == ('"' as u8) || text.data()[j] == ('\'' as u8))
                && EmitCXXHeader::_is_literal_prefix(w) {
                // an encoding prefix: `u8"..."`, `LR"x(...)x"`
                if w.ends_with("R") && text.data()[j] == ('"' as u8) {
                    i = EmitCXXHeader::_past_raw(text, j)
                } else {
                    i = EmitCXXHeader::_past_quoted(text, j)
                }

                continue
            }

            i = j
            if is_cxx_keyword(w) || cxx_reserved_everywhere(w) || (w in seen) {
                continue
            }

            seen.insert(w.copy())
            names.push(w)
        }

        return names
    }

    /// `w` spells a string or character literal's encoding prefix.
    priv static fn _is_literal_prefix(const w: string) -> bool {
        return w == "L"
            || w == "u"
            || w == "U"
            || w == "u8"
            || w == "R"
            || w == "LR"
            || w == "uR"
            || w == "UR"
            || w == "u8R"
    }

    /// The byte after the quoted literal that opens at `at` (`"` or `'`).
    priv static fn _past_quoted(const text: string, at: usize) -> usize {
        var n = text.size()
        var q = text.data()[at]
        var i = at + 1
        while i < n && text.data()[i] != q && text.data()[i] != ('\n' as u8) {
            i += if (text.data()[i] == ('\\' as u8)) => 2 else => 1
        }

        return if (i < n) => i + 1 else => n
    }

    /// The byte after the raw string whose `"` is at `at`: `"x(...)x"`.
    priv static fn _past_raw(const text: string, at: usize) -> usize {
        var open = find(text, "(", at + 1)
        if open == usize::MAX {
            return text.size()
        }

        var close = ")" + text[at + 1..open].copy() + "\""
        var e     = find(text, close, open + 1)
        return if (e == usize::MAX) => text.size() else => e + close.size()
    }

    /// `#include "h"` per ffi header the module imports, as spelled, in
    /// the order the module's own TU parsed them (HeaderSet::include_order);
    /// an `ffi "c"` one inside extern "C". Quoted, so a consumer finds them
    /// through the same -I roots the Kairo build used. A guarded import
    /// keeps its `#if`, so the consumer reads it only where the module's
    /// own parse did.
    priv fn _ffi_lines(self, tu: *TranslationUnit) -> [string] {
        var out: [string]
        if tu->header_set == &null {
            return out
        }

        var unsafe *hs   = unsafe (tu->header_set as unsafe *HeaderSet)
        var        order = hs->include_order()
        for var i: usize in order {
            var c       = i < hs->c_linkage.size() && hs->c_linkage[i] != 0
            var guarded = hs->is_guarded(i)
            var line    = "#include \""
            line += hs->headers[i]
            line += "\""
            if guarded {
                out.push("#if " + hs->guards[i])
            }

            if c {
                out.push("extern \"C\" {")
            }

            out.push(line)
            if c {
                out.push("}")
            }

            if guarded {
                out.push("#endif")
            }
        }

        return out
    }

    /// The path under `dir` this TU's header lands at.
    pub fn path_under(self, const dir: string) -> string {
        var *tu? = self._ctx->tu
        var cg   = CodegenContext(self._ctx, &null, self._psym, self._instances)
        var sp   = Speller(&cg)
        return dir.copy() + "/" + sp.header_path(tu)
    }

    /// Render and write. False if nothing to write or the write failed.
    pub fn write(self, const dir: string) -> bool {
        var p = self.path_under(dir)
        if self.line_directives && self.header_name.is_empty() {
            self.header_name = p.copy()
        }

        if self.layout && self.line_directives {
            Path::make_parent_dirs(p)
            self._prelude_path = Path::join_str(
                Path::real_path_of(Path::parent_of(p)),
                Path::filename_of(p) + ".prelude",
            )
        }

        var text = self.render()
        if text.size() == 0 {
            return false
        }

        if self.layout && self.line_directives {
            EmitCXXHeader::_publish(self._prelude_path, self.prelude, true)
        }

        // The bridge's headers are watched by clangd: an unchanged file is
        // left alone, so an edit that does not touch the interface does not
        // make clangd re-parse every file that includes it. Each file of a
        // header in a cycle is compared on its own: either can change alone.
        Path::make_parent_dirs(p)
        if !self.decl_text.is_empty()
            && !publish_bytes(EmitPlan::decl_unit_path(p), self.decl_text) {
            return false
        }

        if !self.tail_text.is_empty()
            && !EmitCXXHeader::_publish(
                EmitPlan::tail_unit_path(p),
                self.tail_text,
                self.line_directives,
            ) {
            return false
        }

        return EmitCXXHeader::_publish(p, text, self.line_directives)
    }

    /// Writes `text` to `path` whole: clangd and a C++ build may read the
    /// file while it is replaced, and must see the old text or the new,
    /// never a part. `keep_same`: a file that already holds `text` is left
    /// alone.
    priv static fn _publish(const path: string, const text: string, keep_same: bool) -> bool {
        if keep_same {
            var old: string = ""
            if LinkFS::read(path, &old) && (old == text) {
                return true
            }
        }

        return publish_bytes(path, text)
    }
}
