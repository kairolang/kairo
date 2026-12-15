/// --- The Kairo Project ---------------------- Codegen/Sink/TextSink.k --- ///
///
/// EmitSink that writes bytes. The interop header (EmitCXXHeader)
/// and --print-cxx. Same emitter, same fragments as the token
/// stream; only the landing differs.
///
///   Formatting is minimal and deterministic: one space between tokens,
///   a newline after `;` `{` `}` and after a directive, brace-depth
///   indentation. It is a golden-file format, not a style.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Basic/TokenKinds.h"

import AST::LangItems::LowerTargets
import Codegen::Sink::EmitSink::EmitSink
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Support::Ascii::{
    find,
    has_at,
    has_word,
    is_ident_char,
    trim_start,
    utf8_next,
}
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenText::TokenText

pub class TextSink derives EmitSink {
    pub var out: string = ""

    priv var _sm:            *SourceManager
    priv var _tcm:           *TokenCacheManager
    priv var _depth:         usize              = 0
    priv var _at_line_start: bool               = true
    priv var _glue_next:     bool               = false ///< suppress the space before the next token
    priv var _pending_brk:   bool               = false ///< a `}` was written; break unless `;` follows
    priv var _after_op_kw:   bool               = false ///< the last token was `operator`: glue a punctuator to it

    /// Line mode (EmitCXXHeader::line_directives, kals only): each line is
    /// built in `_line` and written at its break, under a `#line` naming the
    /// Kairo file and line of its first located token, or, for a line with
    /// none (guards, includes, glue the emitter invents), under one naming
    /// `self_path` at the line's own number. A directive is written only
    /// where the attribution changes, so a run of lines from consecutive
    /// Kairo lines carries one.
    pub var  line_mode:  bool   = false
    pub var  self_path:  string = ""
    priv var _line:      string = ""
    priv var _line_file: string = ""
    priv var _line_no:   usize  = 0
    priv var _phys:      usize  = 0     ///< lines written to `out`
    priv var _map_file:  string = ""    ///< what the next line of `out` is attributed to
    priv var _map_line:  usize  = 0

    /// Layout mode (EmitCXXHeader::layout, kals' clangd bridge only, on top
    /// of line mode). clangd reports a header location by its PHYSICAL line,
    /// whatever `#line` says, so a jump from C++ into a .k file lands where
    /// the header line is. Here lines are recorded, not written, and
    /// finish_layout() places each one attributed to the Kairo file on the
    /// physical line its declaration has in that file. A line is attributed
    /// to the LOWEST Kairo line among its tokens from the first file named
    /// on it: a declaration's name precedes its parameters and result type.
    pub var  layout:     bool     = false
    pub var  home_path:  string   = "" ///< the module's own .k file, as the source manager names it
    priv var _rec_text:  [string]
    priv var _rec_file:  [string]
    priv var _rec_line:  [usize]
    priv var _rec_dir:   [bool]
    priv var _line_dir:  bool     = false ///< the buffered line is a directive (own physical line)
    priv var _rec_depth: [usize] ///< brace depth after each recorded line
    priv var _rec_stay:  [bool] ///< a forward declaration in_order() keeps where it is
    priv var _in_order:  bool     = false
    priv var _pl_text:   [string] ///< finish_layout: physical line k is index k - 1
    priv var _pl_lock:   [bool] ///< a directive: nothing joins it
    priv var _pl_depth:  [usize] ///< brace depth at the end of the line
    priv var _cursor:    usize    = 0 ///< the last physical line written in order
    priv var _run_dep:   usize    = 0
    priv var _mapped:    bool     = false
    priv var _home:      string   = ""
    priv var _pl_decl:   [usize] ///< the Kairo line placed on this physical one (its own), else 0
    priv var _line_at:   usize    = 0 ///< the physical line of the one `#line` _place_ wrote, else 0
    priv var _fnames:    [string] ///< the Kairo files lines are attributed to, and their ids
    priv var _fids:      [u32]
    priv var _home_fid:  u32      = u32::MAX
    priv var _doc_done:  [usize] ///< Kairo lines whose doc comment is in the header
    priv var _last_word: string   = "" ///< the token _word wrote last (layout: `public :` breaks)
    priv var _enum_at:   usize    = 0 ///< layout: the depth of the enum body being written, else 0
    priv var _c_end:     [usize] ///< finish_layout: the last record of each record's chunk
    priv var _c_kind:    [u8] ///< and the chunk's kind (_chunk_kind_)
    priv var _skip_fwd:  [bool] ///< a forward declaration that claims no line (_lay_)
    priv var _pl_rec:    [usize] ///< the record whose text claimed this physical line, else usize::MAX
    priv var _drop:      [bool] ///< a record of a definition the header leaves out (_mark_drops_)

    /// finish_layout's plan (_plan_), one entry per record: the Kairo line
    /// it claims (0: none), how many physical lines everything up to it
    /// takes whatever the claims are (a directive, the text after one), and
    /// whether it is on the chain of claims the header keeps, with the next
    /// such record.
    priv var _claim:  [usize]
    priv var _taken:  [usize]
    priv var _chain:  [bool]
    priv var _next:   [usize]
    priv var _wanted: [bool] ///< a line some prototype or doc comment goes on: a guard goes elsewhere
    priv var _protos: [bool] ///< a line some prototype goes on

    priv var _cond:    usize           = 0 ///< _lay_: the conditional depth at the cursor
    priv var _low:     usize           = 0 ///< _lay_: the lowest depth the record being placed reaches
    priv var _acc:     [u8] ///< _lay_: the access in effect at each depth (_access_), 0 unknown
    priv var _pl_cond: [usize] ///< conditional depth of the line
    priv var _pl_low:  [usize] ///< the lowest depth on the line
    priv var _pl_acc:  [u8] ///< the access in effect at its end
    priv var _barrier: usize           = 0 ///< no prototype moves to this line or above it
    priv var _cls:     {string: usize} ///< records and their lines, which bound the prototypes that spell `X::`

    /// A namespace-scope declaration that is not a record (an explicit
    /// specialization, an alias, a variable) bounds only the prototypes that
    /// spell its name; _nb_max is the highest of their lines, which bounds a
    /// prototype whose text C++ evaluates (_evaluates_) unless it names
    /// nothing of the header's (_alone_): fail closed there.
    priv var _nb:        {string: usize}
    priv var _nb_max:    usize           = 0
    priv var _names:     {string: usize} ///< each name placed so far at namespace scope: an enum's line, else usize::MAX
    priv var _mem_names: [string] ///< member types and variables, which a member moving up must not pass
    priv var _mem_lines: [usize]

    /// The deferred tail of a header in an include cycle (begin_tail /
    /// end_tail, EmitPlan::tail_unit_path): its text, in line mode, with
    /// `#line` directives naming the tail's own file for what it invents.
    /// Layout: the records from _tail_from to _tail_to, which finish_layout
    /// places like the rest, so every choice about the header's own lines
    /// is the one it makes without a tail, and then leaves out of `out`.
    pub var  tail_out:   string = ""
    priv var _tail_path: string = ""
    priv var _tail_from: usize  = 0
    priv var _tail_to:   usize  = 0
    priv var _lay_skip:  bool   = false ///< _lay_ leaves the tail's records out
    priv var _head_out:  string = ""
    priv var _head_phys: usize  = 0
    priv var _head_file: string = ""
    priv var _head_line: usize  = 0
    priv var _head_self: string = ""

    /// Out-of-line function definitions: left out because their
    /// declaration holds their line, or kept because C++ in the including
    /// file may need the body (constexpr, consteval, a deduced type, an
    /// explicit specialization, internal linkage).
    pub var bodies_dropped: usize = 0
    pub var bodies_needed:  usize = 0

    /// Doc comments carried into a layout header: above their
    /// declaration on the .k file's own lines, on the forward declaration in
    /// the prelude when those lines are taken (classes only), or dropped.
    pub var docs_placed:  usize = 0
    pub var docs_prelude: usize = 0
    pub var docs_dropped: usize = 0

    pub fn TextSink(self, sm: *SourceManager, tcm: *TokenCacheManager) {
        self._sm  = sm
        self._tcm = tcm
    }

    override fn create(self, t: Token) -> bool {
        self._flush_pending()
        self._note(t.range)
        self._word(*TokenText::resolve(t, self._tcm).get_text(), false)
        return true
    }

    override fn create_ident(self, at: SourceRange, const spelling: string) -> bool {
        self._flush_pending()
        self._note(at)
        self._word(spelling.copy(), false)
        // spell() lexes `operator` as a word, not through keyword().
        if spelling == "operator" {
            self._after_op_kw = true
        }

        return true
    }

    /// Spacing is a pure function of the punctuator kind, so a header's text
    /// is identical in every TU that emits the same decl: that is what the
    /// ODR diff compares. `}` defers its line break so `};` stays one line.
    override fn punct(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        var unsafe *p = clang::tok::getPunctuatorSpelling(k)
        if p == &null {
            self.ice_at(at, "TextSink::punct: kind has no punctuator spelling")
        }

        var s = string(unsafe ((p as unsafe *const u8) as *const u8))

        // `::` after `:` keeps its space: `private: ::ns::T f;` glued is
        // `private:::ns::T`, which lexes as `::` `:` and is a syntax error.
        var tight_before = k == clang::tok::semi || k == clang::tok::comma || k == clang::tok::r_paren
                        || k == clang::tok::greater || k == clang::tok::l_paren
                        || (k == clang::tok::coloncolon && self._last_word != ":")
                        || k == clang::tok::less || k == clang::tok::l_square || k == clang::tok::r_square
                        || k == clang::tok::star || k == clang::tok::amp || k == clang::tok::ampamp
                        // `operator+`, not `operator +`: the symbol is part of
                        // the name. `operator double` keeps its space, since
                        // an identifier is not a punctuator.
                        || self._after_op_kw
        var tight_after = k == clang::tok::l_paren
            || k == clang::tok::coloncolon
            || k == clang::tok::less
            || k == clang::tok::l_square
            || k == clang::tok::tilde

        if k == clang::tok::r_brace {
            // Layout mode records each line's depth at its break: the line a
            // pending `}` closes must break before this brace lowers it.
            if self.layout {
                self._flush_pending()
            }

            if self._depth > 0 {
                self._depth -= 1
            }

            if self._depth < self._enum_at {
                self._enum_at = 0
            }

            self._flush_pending()
            self._note(at)
            self._word(s.copy(), false)
            self._pending_brk = true
            return true
        }

        if k == clang::tok::semi { // `};` stays on the line.
            self._pending_brk = false
        }

        if k != clang::tok::semi {
            self._flush_pending()
        }

        var access = (k == clang::tok::colon)
            && ((self._last_word == "public")
                || (self._last_word == "private")
                || (self._last_word == "protected"))
        self._note(at)
        self._word(s.copy(), tight_before)
        if tight_after {
            self._glue_next = true
        }

        if k == clang::tok::semi {
            self.brk()
        }

        // Layout mode: lines a declaration's own tokens would otherwise
        // share with text anchored on an earlier Kairo line, which takes the
        // line's attribution (the lowest) and so the declaration's physical
        // line. An enum's `};` is anchored at the enum, so its variants join
        // the enum's line unless each one breaks after its comma; an access
        // specifier is anchored at the class, so the field after it joins
        // the class's line unless the specifier ends its line. C++ does not
        // care where a line breaks.
        if self.layout
            && (k == clang::tok::comma)
            && (self._enum_at != 0)
            && (self._depth == self._enum_at) {
            self.brk()
        }

        if self.layout && access {
            self.brk()
        }

        if k == clang::tok::l_brace {
            // Not an enum the compiler mints (an ADT's `__kairo_Tag`): its
            // variants share the Kairo lines of the factories C++ calls.
            var head = TextSink::_trim_(self._line)
            var is_enum = self.layout
                && head.starts_with("enum class ")
                && (!head.starts_with(
                    "enum class " + LowerTargets::reserved_stem(),
                ))

            self._depth += 1
            if is_enum {
                self._enum_at = self._depth
            }

            self.brk()
        }

        return true
    }

    override fn keyword(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        var unsafe *kw = clang::tok::getKeywordSpelling(k)
        if kw == &null {
            self.ice_at(at, "TextSink::keyword: kind is not a keyword")
        }

        self._flush_pending()
        self._note(at)
        self._word(
            string(unsafe ((kw as unsafe *const u8) as *const u8)),
            false,
        )

        if k == clang::tok::kw_operator {
            self._after_op_kw = true
        }

        return true
    }

    override fn literal(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        self._flush_pending()
        self._note(at)
        self._word(*TokenText::from_range(at, self._sm).get_text(), false)
        return true
    }

    override fn create_int(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self._flush_pending()
        self._note(at)
        self._word(cxx_v.copy(), false)
        return true
    }

    override fn create_str(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self._flush_pending()
        self._note(at)
        self._word(cxx_v.copy(), false)
        return true
    }

    override fn create_char(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self._flush_pending()
        self._note(at)
        self._word(cxx_v.copy(), false)
        return true
    }

    /// Own line, always. The text is appended with _at_line_start still
    /// true, so without clearing it the trailing brk() is a no-op and the
    /// next directive runs onto this one (`#pragma once#include ...`).
    override fn directive(self, at: SourceRange, const text: string) -> bool {
        self._flush_pending()
        if !self._at_line_start {
            self.brk()
        }

        self._put(text)
        self._at_line_start = false
        self._line_dir      = true
        self.brk()
        return true
    }

    override fn system_header(self, at: SourceRange, const name: string) -> bool {
        return self.directive(at, "#include <" + name + ">")
    }

    override fn in_order(self, on: bool) {
        self._in_order = on
    }

    override fn brk(self) {
        if self._at_line_start {
            return
        }

        if self.line_mode {
            self._flush_line()
        } else {
            self.out += "\n"
        }

        self._at_line_start = true
    }

    priv fn _put(self, const s: string) {
        if self.line_mode {
            self._line += s
        } else {
            self.out += s
        }
    }

    /// The first located token of the line names the line (line mode).
    priv fn _note(self, at: SourceRange) {
        if (!self.line_mode) || (!at.start.is_valid()) || (is_null_addr(self._sm)) {
            return
        }

        if (!self.layout) && (!self._line_file.is_empty()) {
            return
        }

        // Offset 0 is where the emitter anchors what it invents for a whole
        // file (the lowering helpers, namespace braces): not a declaration.
        if self._sm->resolve(at.start).offset == 0 {
            return
        }

        var fl   = self._sm->get_line_col(at.start)
        var name = self._sm->get_filename(fl.file_id as u32)
        if (fl.line == 0) || (!name.ends_with(".k")) {
            return
        }

        if self._line_file.is_empty() {
            if self.layout {
                self._remember_fid_(name, fl.file_id as u32)
            }

            self._line_file = name.copy()
            self._line_no   = fl.line
        } else if (self._line_file == name) && (fl.line < self._line_no) {
            self._line_no = fl.line
        }
    }

    priv fn _flush_line(self) {
        if self.layout {
            self._rec_text.push(self._line.copy())
            self._rec_file.push(self._line_file.copy())
            self._rec_line.push(self._line_no)
            self._rec_dir.push(self._line_dir)
            self._rec_depth.push(self._depth)
            self._rec_stay.push(self._in_order)
            self._line      = ""
            self._line_file = ""
            self._line_no   = 0
            self._line_dir  = false
            return
        }

        self._line_dir = false
        self._emit_line_(self._line_file, self._line_no, self._line)
        self._line      = ""
        self._line_file = ""
        self._line_no   = 0
    }

    /// Line mode: `text` as the next line of `out`, under a `#line` when
    /// it does not follow the last one: Kairo line `line` of `file`, or,
    /// with no file, the physical line it lands on in `self_path`.
    priv fn _emit_line_(self, const at_file: string, at_line: usize, const text: string) {
        var file = at_file.copy()
        var line = at_line
        if file.is_empty() {
            file = self.self_path.copy()
            line = self._phys + 1
            if (self._map_file != file) || (self._map_line != line) {
                line += 1 // the directive takes this physical line
            }
        }

        if (self._map_file != file) || (self._map_line != line) {
            self.out += f"#line {line} \""
            self.out += file
            self.out += "\"\n"
            self._phys += 1
        }

        self.out += text
        self.out += "\n"
        self._phys += 1
        self._map_file = file.copy()
        self._map_line = line + 1
    }

    /// Starts a new file: `out` empties and line mode counts physical lines
    /// from 1 under `path`, so the next line carries its own `#line`.
    priv fn _restart_(self, const path: string) {
        self.out       = ""
        self.self_path = path.copy()
        self._phys     = 0
        self._map_file = ""
        self._map_line = 0
    }

    /// Line mode, at a line start: what follows, up to end_tail, is the
    /// tail written to `path` (tail_out), and what end_tail is followed by
    /// continues the header.
    pub fn begin_tail(self, const path: string) {
        self._flush_pending()
        self.brk()
        self._tail_path = path.copy()
        if self.layout {
            self._tail_from = self._rec_text.size()
            self._tail_to   = self._tail_from
            return
        }

        self._head_out  = self.out.copy()
        self._head_phys = self._phys
        self._head_file = self._map_file.copy()
        self._head_line = self._map_line
        self._head_self = self.self_path.copy()
        self._restart_(path)
    }

    pub fn end_tail(self) {
        self._flush_pending()
        self.brk()
        if self.layout {
            self._tail_to = self._rec_text.size()
            return
        }

        self.tail_out  = self.out.copy()
        self.out       = self._head_out.copy()
        self._phys     = self._head_phys
        self._map_file = self._head_file.copy()
        self._map_line = self._head_line
        self.self_path = self._head_self.copy()
        self._head_out = ""
    }

    /// Lays the recorded lines out (layout mode) into `out` and returns the
    /// PRELUDE, written beside the header and included from its first line.
    /// The prelude holds every line before the first one from the Kairo file
    /// (pragma, lowering helpers, includes) and every forward-declaration
    /// chunk: invented text, with `#ifndef` guards and `#include`s that need
    /// lines of their own, which inline they would take from declarations.
    ///
    /// Then, in emission order: a line from the Kairo file whose line is
    /// still ahead is padded down to that physical line (with one `#line`
    /// naming the file on the line before, the first time there is room, so
    /// presumed and physical lines agree from there on); a line that is
    /// behind, or names no line (a closing brace, glue), continues the
    /// current physical line, since C++ does not care; a directive takes a
    /// fresh line. The emission order is not the Kairo order, so not every
    /// claim can be met: _plan_ picks the longest chain of claims that can,
    /// and a line off the chain is padded to only where the chain still fits
    /// after it. What moves, because nothing C++ needs is passed:
    /// - a namespace-scope prototype. The emitter puts functions after every
    ///   class, so a function declared above a struct would otherwise land
    ///   below it. Each becomes `namespace n { proto; }` on its own Kairo
    ///   line when that line is at namespace scope, outside every
    ///   conditional, and nothing it may need comes later (types are
    ///   forward-declared in the prelude; a class whose nested name it
    ///   spells, a specialization, alias or variable whose name it spells,
    ///   or any other namespace-scope declaration, is a barrier);
    /// - the body of a free function template that spells no name but its own
    ///   and the compiler's: it joins its prototype's line (_raise_body_);
    /// - a member function declaration, up to its own line in the same class
    ///   body (_raise_member_). Text that
    /// claims no line: forward declarations whose definition then has it,
    /// and what declares a name the compiler mints. Text left out:
    /// an out-of-line function definition whose declaration holds its line,
    /// when C++ cannot need its body (_mark_drops_).
    pub fn finish_layout(self, const include_line: string) -> string {
        var n    = self._rec_text.size()
        var home = self._home_file_()
        // The module's own file when the emitter names it and any line is
        // attributed to it: a small module that instantiates an imported
        // template (a `Panic<T, E>`) has more lines from that template's
        // file than from its own.
        for var q: usize = 0; (q < n) && (!self.home_path.is_empty()); ++q {
            if self._rec_file[q] == self.home_path {
                home = self.home_path.copy()
            }
        }

        self._sink_protos_(home)

        // Chunks: records from namespace scope (depth 0) back to it. kind:
        // 0 plain, 1 forward declarations, 2 prototypes.
        var c_end:  [usize]
        var c_kind: [u8]
        var i:      usize   = 0
        while i < n {
            var j = i
            while (j < (n - 1)) && (self._rec_depth[j] != 0) {
                j += 1
            }

            var kind = self._chunk_kind_(i, j)
            for var q = i; q <= j; ++q {
                c_end.push(j)
                c_kind.push(kind)
            }

            i = j + 1
        }

        var first = n
        for var q: usize = 0; (q < n) && (first == n); ++q {
            if (!home.is_empty()) && (self._rec_file[q] == home) && (c_kind[q] != 1) {
                first = q
            }
        }

        // A tail is never part of the prelude, even when the header's own
        // declarations are all forward ones.
        var tail = self._tail_to > self._tail_from
        if tail && (first > self._tail_from) {
            first = self._tail_from
        }

        // The prelude ends outside every conditional it opens: a guard
        // split across the two files compiles in neither.
        var open: usize = 0
        for var q: usize = 0; q < first; ++q {
            open = TextSink::_cond_depth_(
                self._rec_text[q],
                self._rec_dir[q],
                open,
            )
        }

        while (open != 0) && (first < n) {
            open = TextSink::_cond_depth_(
                self._rec_text[first],
                self._rec_dir[first],
                open,
            )

            first += 1
        }

        // A forward declaration standing alone in its chunk's text names
        // its record's Kairo line, which the definition clangd jumps to
        // wants. First every such one claims no line; one whose line no
        // declaration then takes (its definition is placed out of order)
        // claims it again until that settles.
        self._c_end  = c_end.copy()
        self._c_kind = c_kind.copy()
        self._home   = home.copy()
        self._skip_fwd.clear()
        for var q: usize = 0; q < n; ++q {
            self._skip_fwd.push(
                (c_kind[q] == 0)
                    && (q >= first)
                    && (self._rec_file[q] == home)
                    && (self._rec_line[q] > 1)
                    && (!self._rec_dir[q])
                    && TextSink::_is_fwd_(TextSink::_trim_(self._rec_text[q])),
            )
        }

        self._drop.clear()
        for var q: usize = 0; q < n; ++q {
            self._drop.push(false)
        }

        self._want_lines_(first)
        self._lay_(first, include_line)
        if self._mark_drops_(first) {
            self._lay_(first, include_line)
        }

        for var pass: usize = 0; pass < 8; ++pass {
            var changed = false
            for var q: usize = 0; q < n; ++q {
                var at = self._rec_line[q]
                // A record the compiler names (`__kairo_ext_T`, an extend
                // block's) is never what clangd is asked about: its line
                // stays free even then, for whatever the block declares.
                var minted = TextSink::_has_(
                    self._rec_text[q],
                    " " + LowerTargets::reserved_stem(),
                )

                if self._skip_fwd[q]
                    && (!minted)
                    && ((at > self._pl_decl.size()) || (self._pl_decl[at - 1] != at)) {
                    self._skip_fwd[q] = false
                    changed           = true
                }
            }

            if !changed {
                break
            }

            self._lay_(first, include_line)
        }

        // The tail's records leave the header last, after every choice above
        // was made with them in place: _lay_ is one pass in record order, so
        // the header's lines are the ones the full placement gave them.
        // Each one the header keeps goes to tail_out instead, as line mode
        // writes it.
        self.tail_out = ""
        if tail {
            self._lay_skip = true
            self._lay_(first, include_line)
            self._lay_skip = false
            var keep_out  = self.out.copy()
            var keep_self = self.self_path.copy()
            self._restart_(self._tail_path)
            for var q = self._tail_from; q < self._tail_to; ++q {
                if (c_kind[q] != 1) && (!self._drop[q]) {
                    self._emit_line_(
                        self._rec_file[q],
                        self._rec_line[q],
                        self._rec_text[q],
                    )
                }
            }

            self.tail_out  = self.out.copy()
            self.out       = keep_out.copy()
            self.self_path = keep_self.copy()
        }

        // Last, once nothing else is placed or joined: text joined after a
        // `///` line would be commented out.
        self._docs_()

        // A class whose doc found no room above it in the header keeps it on
        // its forward declaration here: clangd shows the doc of any
        // redeclaration, and the prelude has no line numbers to keep.
        var prelude: string  = ""
        var missed:  [usize]
        for var q: usize = 0; q < n; ++q {
            if (q < first) || (c_kind[q] == 1) {
                var at = self._rec_line[q]
                var fwd = TextSink::_class_name_(
                    TextSink::_untemplate_(TextSink::_trim_(self._rec_text[q])),
                )

                if (c_kind[q] == 1)
                    && (!fwd.is_empty())
                    && (self._rec_file[q] == home)
                    && (at > 0)
                    && (!TextSink::_has_line_(self._doc_done, at)) {
                    var top: usize = 0
                    var doc        = self._doc_above_(at, &top)
                    if !doc.is_empty() {
                        var pad = self._rec_text[q].subslice(
                            0,
                            self._rec_text[q].size() - TextSink::_trim_(
                                self._rec_text[q],
                            ).size(),
                        )

                        for var d: usize = 0; d < doc.size(); ++d {
                            prelude += pad.copy() + trim_start(doc[d])
                            prelude += "\n"
                        }

                        self._doc_done.push(at)
                        self.docs_prelude += 1
                    }
                }

                prelude += self._rec_text[q]
                prelude += "\n"
            }
        }

        // What is left: a declaration with a doc that is in neither place.
        for var q: usize = 0; q < n; ++q {
            var at = self._rec_line[q]
            if (self._rec_file[q] != home)
                || (at == 0)
                || self._rec_dir[q]
                || TextSink::_has_line_(self._doc_done, at)
                || TextSink::_has_line_(missed, at) {
                continue
            }

            var top: usize = 0
            if !self._doc_above_(at, &top).is_empty() {
                missed.push(at)
                self.docs_dropped += 1
            }
        }

        self.out = ""
        for var q: usize = 0; q < self._pl_text.size(); ++q {
            self.out += self._pl_text[q]
            self.out += "\n"
        }

        return prelude
    }

    /// finish_layout's placement, from nothing: every record from `first`
    /// on, onto `_pl_text` (_skip_fwd says which forward declarations
    /// claim no line).
    priv fn _lay_(self, first: usize, const include_line: string) {
        var n      = self._rec_text.size()
        var home   = self._home.copy()
        var c_end  = self._c_end.copy()
        var c_kind = self._c_kind.copy()
        self._pl_text.clear()
        self._pl_lock.clear()
        self._pl_depth.clear()
        self._pl_decl.clear()
        self._doc_done.clear()
        self._pl_rec.clear()
        self._pl_text.push(include_line.copy())
        self._pl_lock.push(true)
        self._pl_depth.push(0)
        self._pl_decl.push(0)
        self._pl_rec.push(usize::MAX)
        self._pl_text.push("_Pragma(\"once\")")
        self._pl_lock.push(false)
        self._pl_depth.push(0)
        self._pl_decl.push(0)
        self._pl_rec.push(usize::MAX)
        self._cursor   = 2
        self._run_dep  = 0
        self._mapped   = false
        self._line_at  = 0
        self._home     = home.copy()
        self._home_fid = u32::MAX
        for var f: usize = 0; f < self._fnames.size(); ++f {
            if self._fnames[f] == home {
                self._home_fid = self._fids[f]
            }
        }

        self._barrier = 0
        self._nb_max  = 0
        self._cond    = 0
        self._low     = 0
        self._cls.clear()
        self._nb.clear()
        self._names.clear()
        self._mem_names.clear()
        self._mem_lines.clear()
        self._acc.clear()
        self._pl_cond.clear()
        self._pl_low.clear()
        self._pl_acc.clear()
        for var q: usize = 0; q < 2; ++q {
            self._pl_cond.push(0)
            self._pl_low.push(0)
            self._pl_acc.push(0)
        }

        // Without the tail the plan is still the one made with it.
        if !self._lay_skip {
            self._plan_(first)
        }

        var block_to: usize = 0
        var r               = first
        while r < n {
            if self._lay_skip && (r >= self._tail_from) && (r < self._tail_to) {
                r = self._tail_to
                continue
            }

            var starts_at: usize = 0
            if r > 0 {
                starts_at = self._rec_depth[r - 1]
            }

            if (c_kind[r] == 1) || self._drop[r] {
                r += 1
                continue
            }

            self._low = starts_at
            if self._rec_depth[r] < starts_at {
                self._low = self._rec_depth[r]
            }

            if c_kind[r] == 2 {
                var j = c_end[r]
                for var q = r + 1; q < j; ++q {
                    self._put_proto_(q, r)
                }

                r = j + 1
                continue
            }

            if (starts_at == 0) && (self._cond == 0) {
                if self._raise_body_(r) {
                    r = c_end[r] + 1
                    continue
                }

                if r >= block_to {
                    block_to = self._open_block_(r)
                }
            }

            var text = self._rec_text[r].copy()
            var k    = self._claim[r]
            if self._rec_dir[r] {
                // Both the `#if` and the `#endif` line are inside.
                var after = TextSink::_cond_depth_(text, true, self._cond)
                if after > self._cond {
                    self._cond = after
                }

                self._fresh_(self._cursor + 1, text, self._run_dep)
                self._pl_lock[self._cursor - 1] = true
                self._cond                      = after
            } else if (starts_at == 0)
                && ((r + 1) < n)
                && self._chain[r + 1]
                && (self._claim[r + 1] > self._cursor)
                && TextSink::_is_opener_(text) {
                // The opener shares its declaration's line, so that the lines
                // above stay free for what else goes there; _docs_ lifts it
                // over a doc comment.
                k = self._claim[r + 1]
                self._enter_(r, starts_at)
                self._enter_(r + 1, self._rec_depth[r])
                self._place_(
                    k,
                    TextSink::_trim_(text) + " " + TextSink::_trim_(
                        self._rec_text[r + 1],
                    ),
                    self._rec_depth[r + 1],
                )

                self._pl_rec[k - 1] = r + 1
                r += 1
            } else {
                self._enter_(r, starts_at)
                if (k > self._cursor) && (self._chain[r] || self._fits_(r, k)) {
                    self._place_(k, text, self._rec_depth[r])
                    self._pl_rec[k - 1] = r
                } else if !self._raise_member_(
                    r,
                    k,
                    starts_at,
                    self._access_at_(starts_at),
                ) {
                    self._join_(text, self._rec_depth[r])
                }

                if starts_at >= 2 {
                    self._note_member_(r)
                }
            }

            // A chunk's end: what it declared bounds what may move above it.
            if (c_end[r] == r) && (self._run_dep == 0) {
                self._bound_(r)
            }

            r += 1
        }
    }

    /// What the chunk ending at record `r`, just placed, declares.
    priv fn _bound_(self, r: usize) {
        var j0 = r
        while (j0 > 0) && (self._c_end[j0 - 1] == r) {
            j0 -= 1
        }

        // The chunk's declaration: after its namespace opener, or its first
        // line when it has none (a specialization at global scope).
        var head:  string = ""
        var h0            = TextSink::_trim_(self._rec_text[j0])
        var opener        = TextSink::_is_opener_(h0)
        var hd            = j0
        if opener && ((j0 + 1) <= r) {
            hd   = j0 + 1
            head = TextSink::_trim_(self._rec_text[hd])
        } else if (!opener) && (!self._rec_dir[j0]) {
            head = h0.copy()
        }

        var spec = head.starts_with("template<>") || head.starts_with("template <>")
        var cls = TextSink::_class_name_(TextSink::_untemplate_(head))
        if spec {
            var sn = TextSink::_spec_name_(head)
            if sn.is_empty() {
                self._barrier = self._cursor
            } else {
                self._note_nb_(sn, self._cursor)
            }
        } else if !cls.is_empty() {
            self._cls[cls.copy()] = self._cursor
            // The prelude doesn't declare it: nothing that names it passes.
            if self._rec_stay[hd] {
                self._note_nb_(cls, self._cursor)
            }
        } else if (!head.is_empty()) && (!TextSink::_has_(head, "(")) {
            var vn = TextSink::_var_name_(head)
            if !vn.is_empty() {
                self._note_nb_(vn, self._cursor)
            } else if opener || (j0 < r) {
                self._barrier = self._cursor
            }
        }

        // Every name, for _alone_.
        for var q = j0; q <= r; ++q {
            var at: usize = 0
            if q > 0 {
                at = self._rec_depth[q - 1]
            }

            if (at > 1) || self._rec_dir[q] {
                continue
            }

            var u = TextSink::_untemplate_all_(
                TextSink::_trim_(self._rec_text[q]),
            )

            if u.starts_with("namespace ") || u.starts_with("}") {
                continue
            }

            // Its chunk can start with the witness it tests.
            if u.starts_with("concept ") {
                self._note_nb_(TextSink::_var_name_(u), self._cursor)
            }

            var name = TextSink::_class_name_(u)
            if !name.is_empty() {
                var line = usize::MAX
                if u.starts_with("enum ") {
                    line = self._cursor
                }

                self._names[name.copy()] = line
                continue
            }

            if TextSink::_has_(u, "(") {
                var qual = false
                name = TextSink::_fn_name_(u, &qual)
                if !name.is_empty() {
                    self._names[name.copy()] = usize::MAX
                }
            }

            name = TextSink::_var_name_(u)
            if !name.is_empty() {
                self._names[name.copy()] = usize::MAX
            }
        }
    }

    /// Which Kairo line each record claims, and the claims the header keeps:
    /// the longest chain of declarations whose lines rise in emission order
    /// with room between them for the lines directives take. Taking each
    /// claim that is still ahead instead lets one late line (an interface's
    /// concept, a field C++ orders first) push every declaration after it
    /// off its own.
    ///
    /// Text the compiler names (an ADT's payload structs, tag and union) is
    /// never what clangd is asked about, but it carries its variant's Kairo
    /// line, which the factory C++ calls wants: it, and all of its body,
    /// claims no line.
    priv fn _plan_(self, first: usize) {
        var n = self._rec_text.size()
        self._claim.clear()
        self._taken.clear()
        self._chain.clear()
        self._next.clear()
        for var q: usize = 0; q <= n; ++q {
            self._claim.push(0)
            self._taken.push(0)
            self._chain.push(false)
            self._next.push(usize::MAX)
        }

        // Patience sorting: ends[l] is the record ending the best chain of
        // l + 1 claims, keys[l] its key, prev the record before each.
        var keys:      [usize]
        var ends:      [usize]
        var prev:      [usize]
        var inv_depth: usize   = 0    // the depth inside a body that claims no line
        var fn_depth:  usize   = 0    // the depth inside a function's body
        var taken:     usize   = 0
        var after_dir          = true
        var high:      usize   = 0    // the highest line a method of the class claims
        var high_at:   usize   = 0    // and the depth of its members
        for var q: usize = 0; q < n; ++q {
            prev.push(usize::MAX)
        }

        for var q = first; q < n; ++q {
            var at: usize = 0
            if q > 0 {
                at = self._rec_depth[q - 1]
            }

            if at < inv_depth {
                inv_depth = 0
            }

            if at < fn_depth {
                fn_depth = 0
            }

            self._taken[q] = taken
            if (self._c_kind[q] != 0) || self._drop[q] {
                continue
            }

            if self._rec_dir[q] {
                taken += 1
                after_dir      = true
                self._taken[q] = taken
                continue
            }

            if after_dir {
                taken += 1
                after_dir      = false
                self._taken[q] = taken
            }

            var t = TextSink::_trim_(self._rec_text[q])
            if inv_depth != 0 {
                continue
            }

            if TextSink::_invented_(t) {
                // An extend block's struct holds the block's own functions.
                if (!TextSink::_has_(t, LowerTargets::ext_scope_prefix()))
                    && t.ends_with("{")
                    && (self._rec_depth[q] > at) {
                    inv_depth = self._rec_depth[q]
                }

                continue
            }

            // A forward declaration finish_layout skips claims no line, nor
            // does the tail, which leaves the header.
            if (self._rec_file[q] == self._home)
                && (!self._skip_fwd[q])
                && ((q < self._tail_from) || (q >= self._tail_to)) {
                self._claim[q] = self._rec_line[q]
            }

            var in_body = fn_depth != 0
            var opens   = TextSink::_opens_scope_(t)
            if (!in_body) && t.ends_with("{") && (!opens) {
                fn_depth = self._rec_depth[q]
            }

            // Not a declaration clangd jumps to, or a definition at namespace
            // scope (a function, a constant) whose declaration has the line.
            var k = self._claim[q]
            if in_body
                || (k < (taken + 2))
                || TextSink::_is_fwd_(t)
                || (TextSink::_access_(t) != 0)
                || t.starts_with("namespace ")
                || t.starts_with("}")
                || t.starts_with("{")
                || t.starts_with(")")
                || t.starts_with("extern template")
                || t.starts_with("static_assert")
                || ((at <= 1) && (!opens) && (t.ends_with("{") || self._has_proto_(k))) {
                continue
            }

            // A method written after one declared below it goes back up to
            // its own line (_raise_member_), so it bounds nothing here.
            if opens || (at != high_at) {
                high    = 0
                high_at = at
            }

            if (at >= 2) && TextSink::_is_method_(t) {
                if k < high {
                    continue
                }

                high = k
            }

            // k - taken must not fall, and where it stays taken must rise:
            // one number orders both. On a tie the first claim stays.
            var key       = (k + n - taken) * (n + 1) + taken
            var lo: usize = 0
            var hi        = keys.size()
            while lo < hi {
                var mid = (lo + hi) / 2
                if keys[mid] < key {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }

            if (lo < keys.size()) && (keys[lo] == key) {
                continue
            }

            if lo > 0 {
                prev[q] = ends[lo - 1]
            }

            if lo == keys.size() {
                keys.push(key)
                ends.push(q)
            } else {
                keys[lo] = key
                ends[lo] = q
            }
        }

        self._taken[n] = taken
        if !ends.is_empty() {
            var q = ends[ends.size() - 1]
            while q != usize::MAX {
                self._chain[q] = true
                q              = prev[q]
            }
        }

        var next = usize::MAX
        for var q = n; q > 0; --q {
            self._next[q - 1] = next
            if self._chain[q - 1] {
                next = q - 1
            }
        }
    }

    /// Whether record `q` may take line `k` with the chain still met after it.
    priv fn _fits_(self, q: usize, k: usize) -> bool {
        var x = self._next[q]
        return (x == usize::MAX)
            || ((k < self._claim[x]) && ((k + self._taken[x] - self._taken[q]) <= self._claim[x]))
    }

    /// The lines a guard that can stand anywhere keeps off: a prototype's,
    /// and those of a doc comment and of the opener _docs_ lifts over it.
    priv fn _want_lines_(self, first: usize) {
        self._wanted.clear()
        self._protos.clear()
        for var q = first; q < self._rec_text.size(); ++q {
            var k = self._rec_line[q]
            var t = TextSink::_trim_(self._rec_text[q])
            if (self._rec_file[q] != self._home)
                || (k < 3)
                || self._rec_dir[q]
                || (self._c_kind[q] == 1)
                || t.starts_with("}")
                || t.starts_with("namespace ") {
                continue
            }

            while self._wanted.size() <= k {
                self._wanted.push(false)
                self._protos.push(false)
            }

            if self._c_kind[q] == 2 {
                self._wanted[k] = true
                self._protos[k] = true
            }

            var top: usize = 0
            if (!self._doc_above_(k, &top).is_empty()) && (top > 1) {
                for var d = top - 1; d < k; ++d {
                    self._wanted[d] = true
                }
            }
        }
    }

    priv fn _has_proto_(self, k: usize) -> bool {
        return (k < self._protos.size()) && self._protos[k]
    }

    priv fn _all_free_(self, at: usize, count: usize) -> bool {
        for var d: usize = at; d < (at + count); ++d {
            if (d < self._wanted.size()) && self._wanted[d] {
                return false
            }
        }

        return true
    }

    /// Before the chunk, or the whole conditional, that starts at record `r`
    /// at namespace scope: the line it starts on, if it holds directives. One
    /// with a claim of its own starts as late as that allows, so the lines
    /// before it are outside the conditional; any other goes where no line is
    /// wanted. Returns the record after it.
    priv fn _open_block_(self, r: usize) -> usize {
        var n           = self._rec_text.size()
        var e           = r
        var open: usize = 0
        while e < (n - 1) {
            open = TextSink::_cond_depth_(
                self._rec_text[e],
                self._rec_dir[e],
                open,
            )

            if (open == 0) && (self._rec_depth[e] == 0) {
                break
            }

            e += 1
        }

        var x = self._next[r]
        if self._chain[r] {
            x = r
        }

        // The last line the block can start on.
        var limit = usize::MAX
        if x != usize::MAX {
            limit = self._claim[x] - (self._taken[x] - self._taken[r])
        }

        if (self._taken[e] == self._taken[r]) && (!self._rec_dir[r]) {
            return e + 1
        }

        if (!self._rec_dir[r]) && (limit != usize::MAX) {
            limit -= 1 // the opener's line
        }

        var start = self._cursor + 1
        if (x != usize::MAX) && (x <= e) {
            if limit > start {
                var at = limit
                while (at > start) && (!self._all_free_(at, self._taken[x] - self._taken[r])) {
                    at -= 1
                }

                start = at
                if !self._all_free_(at, self._taken[x] - self._taken[r]) {
                    start = limit
                }
            }
        } else {
            var count = self._taken[e] - self._taken[r] + 1
            var at    = start
            while (at < limit) && (!self._all_free_(at, count)) {
                at += 1
            }

            if self._all_free_(at, count) {
                start = at
            }
        }

        if start > (self._cursor + 1) {
            if (!self._mapped) && self._rec_dir[r] {
                self._map_(start)
            } else {
                self._fresh_(start - 1, "", self._run_dep)
            }
        }

        return e + 1
    }

    priv fn _proto_line_(self, q: usize, open: usize) -> usize {
        if self._rec_file[q] == self._home {
            return self._rec_line[q]
        }

        if self._rec_file[open] == self._home {
            return self._rec_line[open]
        }

        return 0
    }

    /// Places one prototype, record `q` of the chunk opened by record `open`.
    priv fn _put_proto_(self, q: usize, open: usize) {
        var t     = TextSink::_trim_(self._rec_text[q])
        var piece = TextSink::_trim_(self._rec_text[open]) + " " + t + " }"
        var k     = self._proto_line_(q, open)
        var name  = TextSink::_decl_name_(t)
        self._low = 0
        // A line inside a conditional is not there for every includer.
        var hoist = (k >= 2)
            && (k <= self._cursor)
            && (self._cond == 0)
            && (!self._pl_lock[k - 1])
            && (self._pl_depth[k - 1] == 0)
            && (self._pl_cond[k - 1] == 0)
            && (k > self._barrier)
        if hoist && self._bounded_(piece, k) {
            hoist = false
        }

        if hoist
            && (self._nb_max >= k)
            && TextSink::_evaluates_(piece)
            && (!self._alone_(t, name, k)) {
            hoist = false
        }

        var landed = self._cursor
        if (k > self._cursor) && self._fits_(open, k) {
            self._place_(k, piece, 0)
            self._pl_rec[k - 1] = q
            landed              = k
        } else if hoist {
            if self._pl_text[k - 1].is_empty() {
                self._pl_text[k - 1] = piece.copy()
                self._pl_decl[k - 1] = k
                self._pl_rec[k - 1]  = q
            } else {
                self._pl_text[k - 1] += " " + piece
            }

            landed = k
        } else {
            self._join_(piece, 0)
            landed = self._cursor
        }

        if !name.is_empty() {
            self._names[name.copy()] = usize::MAX
        }

        // An extern variable is a name a later prototype may spell.
        if t.starts_with("extern ") && (!name.is_empty()) {
            self._note_nb_(name, landed)
        }
    }

    priv fn _note_nb_(self, const name: string, line: usize) {
        if !((name in self._nb) && (self._nb[name] >= line)) {
            self._nb[name.copy()] = line
        }

        if line > self._nb_max {
            self._nb_max = line
        }
    }

    /// Whether prototype `t` names what is on line `k` or below it: a
    /// declaration that isn't a record, or a name nested in a record.
    priv fn _bounded_(self, const t: string, k: usize) -> bool {
        var i: usize = 0
        while i < t.size() {
            var b = i
            while (i < t.size()) && is_ident_char(t.data()[i]) {
                i += 1
            }

            if i == b {
                i += 1
                continue
            }

            var id = t.subslice(b, i - b)
            if (id in self._nb) && (self._nb[id] >= k) {
                return true
            }

            if (!(id in self._cls)) || (self._cls[id] < k) {
                continue
            }

            // `X::Y`, or `X<int>::Y`.
            var p        = i
            var d: usize = 0
            while (p < t.size()) && ((d != 0) || (t.data()[p] == ('<' as u8))) {
                if t.data()[p] == ('<' as u8) {
                    d += 1
                } else if t.data()[p] == ('>' as u8) {
                    d -= 1
                }

                p += 1
            }

            if has_at(t, p, "::") {
                return true
            }
        }

        return false
    }

    /// A free function template's body, in the chunk at record `r`, joined
    /// to its prototype's line, where clangd's go-to-definition then lands.
    /// Only a body that names nothing (_alone_), not even another header's
    /// declaration: what its template parameters reach is looked up where it
    /// is used.
    priv fn _raise_body_(self, r: usize) -> bool {
        var j = self._c_end[r]
        var h = r + 1
        if (self._c_kind[r] != 0)
            || (h >= j)
            || (self._rec_file[h] != self._home)
            || (!self._is_fn_chunk_(r)) {
            return false
        }

        var qual = false
        var name = TextSink::_fn_name_(
            TextSink::_untemplate_all_(TextSink::_trim_(self._rec_text[h])),
            &qual,
        )

        var k = self._rec_line[h]
        if qual
            || name.is_empty()
            || (name == "operator")
            || (k < 2)
            || (k > self._cursor)
            || (k <= self._barrier)
            || self._pl_lock[k - 1]
            || (self._pl_decl[k - 1] != k)
            || (self._pl_depth[k - 1] != 0)
            || (self._pl_cond[k - 1] != 0) {
            return false
        }

        var c = self._pl_rec[k - 1]
        if (c == usize::MAX)
            || (self._c_kind[c] != 2)
            || (TextSink::_decl_name_(TextSink::_trim_(self._rec_text[c])) != name) {
            return false
        }

        var text: string = ""
        for var q = h; q < j; ++q {
            text += TextSink::_trim_(self._rec_text[q]) + " "
        }

        // A name from another header can need a witness this one writes on a
        // line below `k`: only the compiler's own names may be spelled.
        for var i: usize = 0; (i + 2) <= text.size(); ++i {
            if has_at(text, i, "::") && (!has_at(text, i + 2, LowerTargets::reserved_stem())) {
                return false
            }
        }

        if !self._alone_(text, name, k) {
            return false
        }

        self._pl_text[k - 1] += " " + TextSink::_trim_(self._rec_text[r]) + " " + text + "}"
        return true
    }

    /// Whether the chunk at record `i` is `namespace n {`, one function's
    /// definition, `}`.
    priv fn _is_fn_chunk_(self, i: usize) -> bool {
        var j = self._c_end[i]
        var h = i + 1
        if h >= j {
            return false
        }

        // The shape: one function definition and nothing else.
        var opener = TextSink::_trim_(self._rec_text[i])
        var head   = TextSink::_trim_(self._rec_text[h])
        if (!opener.starts_with("namespace "))
            || (!opener.ends_with("{"))
            || (opener == "namespace {")
            || (TextSink::_openers_(opener) != opener)
            || (self._rec_depth[i] != 1)
            || (!head.ends_with("{"))
            || (self._rec_depth[h] != 2)
            || (TextSink::_trim_(self._rec_text[j]) != "}")
            || (self._rec_depth[j] != 0)
            || (TextSink::_trim_(self._rec_text[j - 1]) != "}")
            || (self._rec_depth[j - 1] != 1) {
            return false
        }

        for var q = i; q <= j; ++q {
            if self._rec_dir[q] || ((q > h) && (q < (j - 1)) && (self._rec_depth[q] < 2)) {
                return false
            }
        }

        var u = TextSink::_untemplate_all_(head)
        return TextSink::_class_name_(u).is_empty()
            && (!u.starts_with("namespace "))
            && (!u.starts_with("using "))
            && TextSink::_has_(u, "(")
    }

    /// A member function's declaration, record `r`, written after members
    /// declared below it (those an `eval if` picks come last): back on its
    /// own line `k` when that is an empty line of the same class body. The
    /// order of member functions means nothing to C++ unless one is virtual,
    /// or names a member type or variable it would pass, or its declaration
    /// is evaluated in place.
    priv fn _raise_member_(self, r: usize, k: usize, at: usize, here: u8) -> bool {
        if (k < 2)
            || (k > self._cursor)
            || (at < 2)
            || (self._rec_depth[r] != at)
            || self._pl_lock[k - 1]
            || (!self._pl_text[k - 1].is_empty())
            || (self._pl_depth[k - 1] != at)
            || (self._pl_cond[k - 1] != self._cond) {
            return false
        }

        var t = TextSink::_trim_(self._rec_text[r])
        if (!TextSink::_is_method_(t)) || TextSink::_evaluates_(t) {
            return false
        }

        // Nothing since left the class, or a conditional's side of it.
        for var q = k; q < self._cursor; ++q {
            if (self._pl_low[q] < at) || (self._pl_cond[q] != self._cond) {
                return false
            }
        }

        for var c = self._mem_names.size(); (c > 0) && (self._mem_lines[c - 1] >= k); --c {
            if has_word(t, self._mem_names[c - 1]) {
                return false
            }
        }

        var there = self._pl_acc[k - 1]
        if (here == 0) || (there == 0) {
            return false
        }

        self._pl_text[k - 1] = TextSink::_with_access_(t, here, there)
        self._pl_decl[k - 1] = k
        self._pl_rec[k - 1]  = r
        return true
    }

    /// The access in effect after record `r`, which starts at depth `at`.
    priv fn _enter_(self, r: usize, at: usize) {
        var t  = TextSink::_trim_(self._rec_text[r])
        var to = self._rec_depth[r]
        while (self._acc.size() <= at) || (self._acc.size() <= to) {
            self._acc.push(0)
        }

        var a = TextSink::_access_(t)
        if a != 0 {
            self._acc[at] = a
        } else if to > at {
            self._acc[to] = TextSink::_default_access_(t)
        }
    }

    /// A member type, alias or variable, for _raise_member_.
    priv fn _note_member_(self, r: usize) {
        var t = TextSink::_untemplate_all_(TextSink::_trim_(self._rec_text[r]))

        var name = TextSink::_class_name_(t)
        if name.is_empty() && (!TextSink::_is_method_(t)) {
            name = TextSink::_var_name_(t)
        }

        if !name.is_empty() {
            self._mem_names.push(name.copy())
            self._mem_lines.push(self._cursor)
        }
    }

    /// Whether the template `t` spells its own name `own` once and no other
    /// name the header has declared so far, but for enums above line `k`.
    /// Such text can stand on line `k`: it needs nothing below it. Any other
    /// name may bring in one that is (a function whose result type is a class
    /// further down).
    priv fn _alone_(self, const t: string, const own: string, k: usize) -> bool {
        if own.is_empty() || (!t.starts_with("template<")) || t.starts_with("template<>") {
            return false
        }

        var seen: usize = 0
        var i:    usize = 0
        while i < t.size() {
            var b = i
            while (i < t.size()) && is_ident_char(t.data()[i]) {
                i += 1
            }

            if i == b {
                i += 1
                continue
            }

            var id = t.subslice(b, i - b)
            if id == own {
                seen += 1
            } else if (id in self._names) && (self._names[id] >= k) {
                return false
            }
        }

        return seen == 1
    }

    /// Prototypes of the module's own that come before the first record the
    /// prelude cannot hold do not end it: they move after the text that
    /// follows them (guards of witnesses and tuples, four lines each) as far
    /// as that names none of them.
    priv fn _sink_protos_(self, const home: string) {
        var n = self._rec_text.size()
        if self._tail_to > self._tail_from {
            n = self._tail_from
        }

        var order:      [usize]      // the records in front, then those that sink
        var sunk:       [usize]
        var names:      [string]
        var keep_order: usize    = 0
        var keep_sunk:  usize    = 0
        var keep_to:    usize    = 0
        var open:       usize    = 0
        var i:          usize    = 0
        while i < n {
            var j    = i
            var ours = self._rec_file[i] == home
            while (j < (n - 1)) && (self._rec_depth[j] != 0) {
                j += 1
                ours = ours || (self._rec_file[j] == home)
            }

            var kind = self._chunk_kind_(i, j)
            if ours && (kind != 1) {
                if (kind != 2) || (open != 0) {
                    break
                }

                var named = true
                for var q = i + 1; q < j; ++q {
                    names.push(
                        TextSink::_decl_name_(
                            TextSink::_trim_(self._rec_text[q]),
                        ),
                    )

                    named = named && (!names[names.size() - 1].is_empty())
                }

                if !named {
                    break
                }

                for var q = i; q <= j; ++q {
                    sunk.push(q)
                }
            } else {
                var clear = true
                for var q = i; clear && (q <= j); ++q {
                    if self._rec_dir[q] {
                        clear = names.is_empty()
                            || (!TextSink::_has_(self._rec_text[q], "#include"))
                    }

                    for var c: usize = 0; clear && (c < names.size()); ++c {
                        clear = !has_word(self._rec_text[q], names[c])
                    }
                }

                if !clear {
                    break
                }

                for var q = i; q <= j; ++q {
                    order.push(q)
                    open = TextSink::_cond_depth_(
                        self._rec_text[q],
                        self._rec_dir[q],
                        open,
                    )
                }

                if open == 0 {
                    keep_order = order.size()
                    keep_sunk  = sunk.size()
                    keep_to    = j + 1
                }
            }

            i = j + 1
        }

        if keep_sunk == 0 {
            return
        }

        var text:  [string]
        var file:  [string]
        var line:  [usize]
        var dir:   [bool]
        var depth: [usize]
        var stay:  [bool]
        for var p: usize = 0; p < self._rec_text.size(); ++p {
            var q = p
            if p < keep_order {
                q = order[p]
            } else if p < keep_to {
                q = sunk[p - keep_order]
            }

            text.push(self._rec_text[q].copy())
            file.push(self._rec_file[q].copy())
            line.push(self._rec_line[q])
            dir.push(self._rec_dir[q])
            depth.push(self._rec_depth[q])
            stay.push(self._rec_stay[q])
        }

        self._rec_text  = text.copy()
        self._rec_file  = file.copy()
        self._rec_line  = line.copy()
        self._rec_dir   = dir.copy()
        self._rec_depth = depth.copy()
        self._rec_stay  = stay.copy()
    }

    /// Out-of-line function definitions the header leaves out, from the
    /// placement just made; true if any. The emitter writes inline
    /// and template bodies after every class, where clangd's go-to-definition
    /// then lands, though their declarations hold their Kairo lines. A body
    /// clangd does not need goes, so the jump falls back to the declaration.
    /// What C++ in the including file can need a body for, it keeps:
    /// constant evaluation (constexpr, consteval), a deduced type (`auto`),
    /// an explicit specialization (without it the primary template would be
    /// used), internal linkage (an undefined `static` is a warning at every
    /// use). A body is dropped only when every check passes, so a definition
    /// is never the only declaration left out:
    /// - its chunk is `namespace n {`, the head ending in `{`, the body, `}`, `}`;
    /// - its head claimed no line, and its Kairo line is claimed by its
    ///   declaration: for a member, a line inside a class spelling its name
    ///   (never a friend, never the class head); for a free function, a
    ///   prototype with the same text but `inline`.
    /// A definition whose declaration is elsewhere keeps its body: dropping
    /// it would gain nothing, and the definition may be what clangd finds.
    priv fn _mark_drops_(self, first: usize) -> bool {
        var n   = self._rec_text.size()
        var any = false
        var j0  = first
        while j0 < n {
            var j = self._c_end[j0]
            var h = j0 + 1
            if (self._c_kind[j0] != 0) || (h >= j) || (self._rec_file[h] != self._home) {
                j0 = j + 1
                continue
            }

            if !self._is_fn_chunk_(j0) {
                j0 = j + 1
                continue
            }

            var head = TextSink::_trim_(self._rec_text[h])
            var u    = TextSink::_untemplate_all_(head)

            // What C++ beyond the header can need the body for.
            if has_word(head, "constexpr")
                || has_word(head, "consteval")
                || has_word(head, "auto")
                || has_word(head, "static")
                || has_word(head, "extern")
                || TextSink::_has_(head, "template<>")
                || TextSink::_has_(head, "template <>") {
                self.bodies_needed += 1
                j0 = j + 1
                continue
            }

            var qual = false
            var name = TextSink::_fn_name_(u, &qual)
            var k    = self._rec_line[h]
            var c    = usize::MAX
            if (!name.is_empty())
                && (k >= 2)
                && (k <= self._pl_text.size())
                && (self._pl_decl[k - 1] == k) {
                c = self._pl_rec[k - 1]
            }

            var held = (c != usize::MAX)
                && (c != h)
                && (self._rec_file[c] == self._home)
                && (!self._rec_dir[c])
            if held {
                var t = TextSink::_trim_(self._rec_text[c])
                if qual {
                    held = (self._c_kind[c] == 0)
                        && (self._rec_depth[c] >= 2)
                        && has_word(t, name)
                        && (!has_word(t, "friend"))
                        && TextSink::_class_name_(TextSink::_untemplate_all_(t)).is_empty()
                } else {
                    // Any prototype on that line: an overload declared beside
                    // its function (a deducing one, Speller::
                    // deducing_overloads) shares the function's line, and the
                    // line's first claimer is the function's prototype.
                    held = false
                    var key = TextSink::_proto_key_(head)
                    for var q = c; (q < n) && (q < (c + 16)) && (!held); ++q {
                        held = (q != h)
                            && (self._rec_line[q] == k)
                            && (self._c_kind[q] == 2)
                            && (self._rec_file[q] == self._home)
                            && (!self._rec_dir[q])
                            && (TextSink::_proto_key_(
                                TextSink::_trim_(self._rec_text[q]),
                            ) == key)
                    }
                }
            }

            if held {
                for var q = j0; q <= j; ++q {
                    self._drop[q] = true
                }

                self.bodies_dropped += 1
                any = true
            }

            j0 = j + 1
        }

        return any
    }

    priv static fn _is_opener_(const text: string) -> bool {
        var t = TextSink::_trim_(text)
        return t.starts_with("namespace ") && t.ends_with("{")
    }

    /// A line whose `{` opens a namespace, a record or an enum, not a
    /// function's body or an initializer.
    priv static fn _opens_scope_(const t: string) -> bool {
        var u = TextSink::_untemplate_all_(t)
        if u.starts_with("template<>") {
            u = TextSink::_trim_(u.subslice(10, u.size() - 10))
        }

        // A constrained specialization: past the clause's parentheses.
        if u.starts_with("requires(") {
            var d: usize = 0
            var p: usize = 8
            while p < u.size() {
                if u.data()[p] == ('(' as u8) {
                    d += 1
                } else if u.data()[p] == (')' as u8) {
                    d -= 1
                }

                p += 1
                if d == 0 {
                    break
                }
            }

            u = TextSink::_trim_(u.subslice(p, u.size() - p))
        }

        return u.ends_with("{")
            && (u.starts_with("namespace ")
                || u.starts_with("extern \"")
                || (!TextSink::_class_name_(u).is_empty()))
    }

    /// An access specifier's line: 1 public, 2 private, 3 protected; else 0.
    priv static fn _access_(const t: string) -> u8 {
        for var a: u8 = 1; a <= 3; ++a {
            if t == TextSink::_access_text_(a) {
                return a
            }
        }

        return 0
    }

    priv static fn _access_text_(a: u8) -> string {
        if a == 1 {
            return "public :"
        }

        if a == 2 {
            return "private :"
        }

        return "protected :"
    }

    /// The access a record's body, opened by line `t`, starts with.
    priv static fn _default_access_(const t: string) -> u8 {
        var u = TextSink::_untemplate_all_(t)
        if u.starts_with("class ") {
            return 2
        }

        if u.starts_with("struct ") {
            return 1
        }

        return 0
    }

    /// Member `t`, of access `here`, for a place where `there` is in effect.
    priv static fn _with_access_(const t: string, here: u8, there: u8) -> string {
        if here == there {
            return t.copy()
        }

        return TextSink::_access_text_(here) + " " + t + " " + TextSink::_access_text_(
            there,
        )
    }

    /// The name a prototype or an `extern` variable declares; "" for an
    /// operator, which text can use without spelling it.
    priv static fn _decl_name_(const t: string) -> string {
        if t.starts_with("extern ") && (!t.starts_with("extern \"")) {
            var e = find(t, " __attribute__", 0)
            if e == usize::MAX {
                return TextSink::_var_name_(t)
            }

            return TextSink::_var_name_(t.subslice(0, e) + ";")
        }

        var qual = false
        var name = TextSink::_fn_name_(TextSink::_untemplate_all_(t), &qual)
        if name == "operator" {
            return ""
        }

        return name
    }

    /// A non-virtual member function's declaration, by its shape: a name, one
    /// balanced parameter list, then only `const`, `noexcept`, `&` and `;`.
    /// A field whose type has a parameter list never reads so.
    priv static fn _is_method_(const t: string) -> bool {
        var u = TextSink::_untemplate_all_(t)
        if (!u.ends_with(";"))
            || has_word(u, "operator")
            || has_word(u, "virtual")
            || has_word(u, "friend")
            || has_word(u, "using")
            || TextSink::_has_(u, "static_assert") {
            return false
        }

        var qual = false
        var name = TextSink::_fn_name_(u, &qual)
        if qual || name.is_empty() {
            return false
        }

        // The parameter list: the last `(` outside every bracket.
        var angle: usize = 0
        var paren: usize = 0
        var from         = usize::MAX
        var to:    usize = 0
        for var i: usize = 0; i < u.size(); ++i {
            var c = u.data()[i]
            if c == ('(' as u8) {
                if (angle == 0) && (paren == 0) {
                    from = i
                }

                paren += 1
            } else if c == (')' as u8) {
                if paren == 0 {
                    return false
                }

                paren -= 1
                if (angle == 0) && (paren == 0) {
                    to = i + 1
                }
            } else if (paren == 0) && (c == ('<' as u8)) {
                angle += 1
            } else if (paren == 0) && (c == ('>' as u8)) {
                if angle == 0 {
                    return false
                }

                angle -= 1
            }
        }

        // `T x = __kairo_init_x();` is a field, and fields keep their order.
        if (from == usize::MAX)
            || (to <= from)
            || (angle != 0)
            || (paren != 0)
            || TextSink::_has_(u.subslice(0, from), "=") {
            return false
        }

        var b = from
        while (b > 0) && is_ident_char(u.data()[b - 1]) {
            b -= 1
        }

        if u.subslice(b, from - b) != name {
            return false
        }

        var rest       = u.subslice(to, u.size() - to)
        var i:   usize = 0
        while i < rest.size() {
            var at = i
            while (i < rest.size()) && is_ident_char(rest.data()[i]) {
                i += 1
            }

            if i == at {
                var c = rest.data()[i]
                if (c != (' ' as u8)) && (c != ('&' as u8)) && (c != (';' as u8)) {
                    return false
                }

                i += 1
                continue
            }

            var w = rest.subslice(at, i - at)
            if (w != "const") && (w != "noexcept") {
                return false
            }
        }

        return true
    }

    /// The preprocessor conditional depth after record `t` (a directive
    /// when `dir`), from `d`.
    priv static fn _cond_depth_(const t: string, dir: bool, d: usize) -> usize {
        if !dir {
            return d
        }

        var s = trim_start(t)
        if s.starts_with("#if") {
            return d + 1
        }

        if s.starts_with("#endif") && (d > 0) {
            return d - 1
        }

        return d
    }

    /// `t` without every leading `template<...>` head (a member template
    /// of a class template has two); `template<>` is kept.
    priv static fn _untemplate_all_(const t: string) -> string {
        var u = t.copy()
        while u.starts_with("template<") && (!u.starts_with("template<>")) {
            var v = TextSink::_untemplate_(u)
            if v.size() == u.size() {
                break
            }

            u = v.copy()
        }

        return u
    }

    /// The name a function head (no template head) declares, and in `qual`
    /// whether it is qualified (`X<T>::f`, `X::~X`, `X::operator[]`): an
    /// operator is `operator`; else the identifier before the first `(`
    /// that is not a type or attribute spelling (`decltype(sizeof(0))`).
    priv static fn _fn_name_(const u: string, qual: *bool) -> string {
        *qual = false
        if has_word(u, "operator") {
            *qual = TextSink::_has_(u, "::operator")
            return "operator"
        }

        for var i: usize = 0; i < u.size(); ++i {
            if u.data()[i] != ('(' as u8) {
                continue
            }

            var e = i
            while (e > 0) && (u.data()[e - 1] == (' ' as u8)) {
                e -= 1
            }

            var b = e
            while (b > 0) && is_ident_char(u.data()[b - 1]) {
                b -= 1
            }

            var id = u.subslice(b, e - b)
            if id.is_empty()
                || (id == "decltype")
                || (id == "sizeof")
                || (id == "alignof")
                || (id == "__attribute__")
                || (id == "noexcept")
                || (id == "alignas")
                || (id == "requires") {
                continue
            }

            var p = b
            if (p > 0) && (u.data()[p - 1] == ('~' as u8)) { // `~X`
                p -= 1
            }

            *qual = (p >= 2) && (u.data()[p - 1] == (':' as u8)) && (u.data()[p - 2] == (':' as u8))
            return id
        }

        return ""
    }

    /// A free function's prototype or definition head as one key: its
    /// tokens without `inline`, attributes (`[[noreturn]]` and
    /// `__attribute__((...))` sit on the prototype only) and the trailing
    /// `;` or `{`, with a space kept only between two identifier characters
    /// (`inline::T` and `>::T` spell the same tokens). What is left is the
    /// signature: two heads with one key declare one function. The
    /// prototype is the emitter's spelling of the same declaration, so they
    /// agree unless one carries something the other does not, and then
    /// nothing is dropped.
    priv static fn _proto_key_(const t: string) -> string {
        var s = TextSink::_trim_(t)
        if s.ends_with(";") || s.ends_with("{") {
            s = s.subslice(0, s.size() - 1)
        }

        var bare: string = ""
        var i:    usize  = 0
        while i < s.size() {
            var rest   = s.subslice(i, s.size() - i)
            var before = (i > 0) && is_ident_char(s.data()[i - 1])
            if (!before)
                && rest.starts_with("inline")
                && ((rest.size() == 6) || (!is_ident_char(rest.data()[6]))) {
                bare += " "
                i += 6
                continue
            }

            // An attribute: through its balanced brackets or parentheses.
            var open: u8 = 0
            if rest.starts_with("[[") {
                open = ('[' as u8)
            } else if (!before) && rest.starts_with("__attribute__") {
                open = ('(' as u8)
            }

            if open != 0 {
                var close: u8 = (']' as u8)
                if open == ('(' as u8) {
                    close = (')' as u8)
                }

                var d:   usize = 0
                var e          = i
                var seen       = false
                while e < s.size() {
                    if s.data()[e] == open {
                        d += 1
                        seen = true
                    } else if s.data()[e] == close {
                        d -= 1
                        if seen && (d == 0) {
                            break
                        }
                    }

                    e += 1
                }

                if e >= s.size() {
                    return s // unbalanced: a key nothing else has
                }

                bare += " "
                i = e + 1
                continue
            }

            var e = utf8_next(s, i)
            bare += s[i..e]
            i = e
        }

        var out: string = ""
        for var p: usize = 0; p < bare.size(); ++p {
            if bare.data()[p] != (' ' as u8) {
                var e = utf8_next(bare, p)
                out += bare[p..e]
                p = e - 1
                continue
            }

            var q = p
            while (q < bare.size()) && (bare.data()[q] == (' ' as u8)) {
                q += 1
            }

            if (out.size() > 0)
                && (q < bare.size())
                && is_ident_char(out.data()[out.size() - 1])
                && is_ident_char(bare.data()[q]) {
                out += " "
            }

            p = q - 1
        }

        return out
    }

    /// The Kairo file most lines are attributed to: the module's own.
    priv fn _home_file_(self) -> string {
        var names:  [string]
        var counts: [usize]
        for var i: usize = 0; i < self._rec_file.size(); ++i {
            if self._rec_file[i].is_empty() {
                continue
            }

            var found = false
            for var k: usize = 0; k < names.size(); ++k {
                if names[k] == self._rec_file[i] {
                    counts[k] += 1
                    found = true
                }
            }

            if !found {
                names.push(self._rec_file[i].copy())
                counts.push(1)
            }
        }

        var home: string = ""
        var best: usize  = 0
        for var k: usize = 0; k < names.size(); ++k {
            if counts[k] > best {
                best = counts[k]
                home = names[k].copy()
            }
        }

        return home
    }

    /// 1: `namespace n {` + forward declarations + `}`; 2: the same with
    /// plain prototypes (no body, no default argument); else 0.
    priv fn _chunk_kind_(self, i: usize, j: usize) -> u8 {
        if (j < (i + 2))
            || (!TextSink::_trim_(self._rec_text[i]).starts_with("namespace "))
            || (!TextSink::_trim_(self._rec_text[i]).ends_with("{"))
            || (TextSink::_trim_(self._rec_text[j]) != "}") {
            return 0
        }

        var fwd   = true
        var proto = true
        for var q = i; q <= j; ++q {
            if self._rec_dir[q] || self._rec_stay[q] || ((q < j) && (self._rec_depth[q] > 1)) {
                return 0
            }

            if (q == i) || (q == j) {
                continue
            }

            var t        = TextSink::_trim_(self._rec_text[q])
            var decl_end = t.ends_with(";") && (!TextSink::_has_(t, "="))
            var tag = t.starts_with("struct ")
                || t.starts_with("class ")
                || t.starts_with("union ")
                || t.starts_with("enum ")
                || t.starts_with("template<")
            if (!decl_end) || (!tag) || TextSink::_has_(t, "(") {
                fwd = false
            }

            var ext_var = t.starts_with("extern ")
                && (!t.starts_with("extern template"))
                && (!t.starts_with("extern \""))
            if (!decl_end)
                || ((!TextSink::_has_(t, "(")) && (!ext_var))
                || t.starts_with("using ")
                || t.starts_with("static_assert")
                || t.starts_with("extern template") {
                proto = false
            }
        }

        if fwd {
            return 1
        }

        if proto {
            return 2
        }

        return 0
    }

    /// Text on physical line `k` (ahead of the cursor), with the first
    /// `#line` naming the Kairo file on the line before it when there is room.
    priv fn _place_(self, k: usize, const text: string, depth_after: usize) {
        if (!self._mapped) && (k >= (self._cursor + 2)) {
            self._map_(k)
        }

        self._fresh_(k, text, depth_after)
        self._pl_decl[k - 1] = k
    }

    /// The one `#line`, above line `k`, at least two past the cursor.
    priv fn _map_(self, k: usize) {
        self._fresh_(k - 1, f"#line {k} \"" + self._home + "\"", self._run_dep)

        self._pl_lock[k - 2] = true
        self._mapped         = true
        self._line_at        = k - 1
    }

    /// Text on line `k`, the lines between padded with nothing.
    priv fn _fresh_(self, k: usize, const text: string, depth_after: usize) {
        while self._pl_text.size() < (k - 1) {
            self._pl_text.push("")
            self._pl_lock.push(false)
            self._pl_depth.push(self._run_dep)
            self._pl_decl.push(0)
            self._pl_rec.push(usize::MAX)
            self._pl_cond.push(self._cond)
            self._pl_low.push(self._run_dep)
            self._pl_acc.push(self._access_at_(self._run_dep))
        }

        self._pl_text.push(text.copy())
        self._pl_lock.push(false)
        self._pl_depth.push(depth_after)
        self._pl_decl.push(0)
        self._pl_rec.push(usize::MAX)
        self._pl_cond.push(self._cond)
        self._pl_low.push(self._low)
        self._pl_acc.push(self._access_at_(depth_after))
        self._cursor  = k
        self._run_dep = depth_after
    }

    priv fn _access_at_(self, depth: usize) -> u8 {
        if depth < self._acc.size() {
            return self._acc[depth]
        }

        return 0
    }

    priv fn _remember_fid_(self, const name: string, fid: u32) {
        for var f: usize = 0; f < self._fnames.size(); ++f {
            if self._fnames[f] == name {
                return
            }
        }

        self._fnames.push(name.copy())
        self._fids.push(fid)
    }

    priv static fn _has_line_(const set: [usize], k: usize) -> bool {
        for var i: usize = 0; i < set.size(); ++i {
            if set[i] == k {
                return true
            }
        }

        return false
    }

    /// The `///` block directly above line `k` of the home .k file, top
    /// line first, as written (`top`: its first line). The block kals'
    /// hover shows (Hovers.k doc_): attribute lines between it and the
    /// declaration are passed over, a bare `//` ends it, and a block opening
    /// with a `/// ---` rule is the file's license banner, not a doc.
    priv fn _doc_above_(self, k: usize, top: *usize) -> [string] {
        var rev:  [string]
        var none: [string]
        if (self._home_fid == u32::MAX) || (is_null_addr(self._sm)) {
            return none
        }

        var j = k
        while j > 1 {
            var s = trim_start(
                self._sm->get_line_text(self._home_fid, (j - 1) as u32),
            )

            if s.starts_with("///") {
                rev.push(
                    self._sm->get_line_text(self._home_fid, (j - 1) as u32),
                )

                j -= 1
                continue
            }

            if s.starts_with("@") && rev.is_empty() {
                j -= 1
                continue
            }

            break
        }

        if rev.is_empty() || trim_start(rev[rev.size() - 1]).starts_with("/// ---") {
            return none
        }

        var out: [string]
        for var i: usize = rev.size(); i > 0; --i {
            out.push(TextSink::_doc_line_(rev[i - 1]))
        }

        *top = j
        return out
    }

    /// A doc line as C++ text: as written, but never ending in `\`, which
    /// would splice the next line (the declaration) into the comment.
    priv static fn _doc_line_(const s: string) -> string {
        var e = s.size()
        while (e > 0)
            && ((s.data()[e - 1] == (' ' as u8))
                || (s.data()[e - 1] == ('\t' as u8))
                || (s.data()[e - 1] == ('\r' as u8))
                || (s.data()[e - 1] == ('\\' as u8))) {
            e -= 1
        }

        return s.subslice(0, e)
    }

    /// The leading `namespace n {` openers of a header line ("" if none).
    priv static fn _openers_(const t: string) -> string {
        var p: usize = 0
        while (p < t.size()) && (t.data()[p] == (' ' as u8)) {
            p += 1
        }

        var end: usize = 0
        while t.subslice(p, t.size() - p).starts_with("namespace ") {
            var q = p + 10
            while (q < t.size())
                && (t.data()[q] != ('{' as u8))
                && (t.data()[q] != (';' as u8))
                && (t.data()[q] != ('(' as u8))
                && (t.data()[q] != ('}' as u8)) {
                q += 1
            }

            if (q >= t.size()) || (t.data()[q] != ('{' as u8)) {
                break
            }

            p   = q + 1
            end = p
            while (p < t.size()) && (t.data()[p] == (' ' as u8)) {
                p += 1
            }
        }

        return t.subslice(0, end)
    }

    /// Puts each placed declaration's doc comment on the lines it has in
    /// the .k file, directly above the declaration. Only where every
    /// one of those lines is empty in the header: nothing is ever moved to
    /// make room. clangd attaches a comment to the next declaration only
    /// across whitespace (no `;{}#`), so a declaration line that opens with
    /// its namespace (`namespace n { class C {`) has the opener moved to the
    /// line above the comment, across nothing but those empty lines; and the
    /// one `#line` _place_ wrote, if it is among them, moves above it too
    /// (or goes: under the overlay the header is named by its .k path
    /// already, so it only restates that).
    priv fn _docs_(self) {
        if self._home_fid == u32::MAX {
            return
        }

        for var k: usize = 2; k <= self._pl_text.size(); ++k {
            if self._pl_decl[k - 1] != k {
                continue
            }

            var top: usize = 0
            var doc        = self._doc_above_(k, &top)
            if doc.is_empty() || (top < 2) {
                continue
            }

            var fits    = true
            var has_dir = false
            for var j = top; j < k; ++j {
                if j == self._line_at {
                    has_dir = true
                } else if self._pl_lock[j - 1]
                    || (!TextSink::_trim_(self._pl_text[j - 1]).is_empty()) {
                    fits = false
                }
            }

            var open  = TextSink::_openers_(self._pl_text[k - 1])
            var above = top - 1 // the opener's line, and the `#line`'s
            if (!open.is_empty())
                && ((above < 1) || self._pl_lock[above - 1] || (above == self._line_at)) {
                fits = false
            }

            if !fits {
                continue
            }

            if has_dir {
                var to = above
                if !open.is_empty() {
                    to = above - 1
                }

                var old = self._line_at
                self._pl_text[old - 1] = ""
                self._pl_lock[old - 1] = false
                self._line_at          = 0
                if (to >= 3)
                    && (!self._pl_lock[to - 1])
                    && TextSink::_trim_(self._pl_text[to - 1]).is_empty() {
                    self._pl_text[to - 1] = f"#line {to + 1} \"" + self._home + "\""
                    self._pl_lock[to - 1] = true
                    self._line_at         = to
                }
            }

            if !open.is_empty() {
                var rest = self._pl_text[k - 1].subslice(
                    open.size(),
                    self._pl_text[k - 1].size() - open.size(),
                )

                self._pl_text[k - 1] = TextSink::_trim_(rest)
                if TextSink::_trim_(self._pl_text[above - 1]).is_empty() {
                    self._pl_text[above - 1] = TextSink::_trim_(open)
                } else {
                    self._pl_text[above - 1] += " " + TextSink::_trim_(open)
                }
            }

            for var d: usize = 0; d < doc.size(); ++d {
                self._pl_text[top + d - 1] = doc[d].copy()
                self._pl_lock[top + d - 1] = true
            }

            self._doc_done.push(k)
            self.docs_placed += 1
        }
    }

    /// Text continuing the current physical line (a fresh one after a directive).
    priv fn _join_(self, const text: string, depth_after: usize) {
        if self._pl_lock[self._cursor - 1] {
            self._fresh_(self._cursor + 1, text, depth_after)
            return
        }

        self._pl_text[self._cursor - 1] += " " + TextSink::_trim_(text)
        self._pl_depth[self._cursor - 1] = depth_after
        self._pl_acc[self._cursor - 1]   = self._access_at_(depth_after)
        if self._low < self._pl_low[self._cursor - 1] {
            self._pl_low[self._cursor - 1] = self._low
        }

        self._run_dep = depth_after
    }

    /// The record a namespace-scope chunk's first inner line defines
    /// (`struct Point {`, `enum class E : int {`), or "".
    priv static fn _class_name_(const t: string) -> string {
        var at: usize = 0
        if t.starts_with("struct ") {
            at = 7
        } else if t.starts_with("class ") {
            at = 6
        } else if t.starts_with("union ") {
            at = 6
        } else if t.starts_with("enum class ") {
            at = 11
        } else if t.starts_with("enum ") {
            at = 5
        } else {
            return ""
        }

        at = TextSink::_skip_attrs_(t, at)
        var e = at
        while (e < t.size())
            && (((t.data()[e] >= ('a' as u8)) && (t.data()[e] <= ('z' as u8)))
                || ((t.data()[e] >= ('A' as u8)) && (t.data()[e] <= ('Z' as u8)))
                || ((t.data()[e] >= ('0' as u8)) && (t.data()[e] <= ('9' as u8)))
                || (t.data()[e] == ('_' as u8))) {
            e += 1
        }

        return t.subslice(at, e - at)
    }

    /// The offset in `t`, from `at`, after a record head's attributes
    /// (`__attribute__((trivial_abi)) `, `alignas(16) `, `[[...]] `).
    priv static fn _skip_attrs_(const t: string, at: usize) -> usize {
        var p = at
        while has_at(t, p, "__attribute__") || has_at(t, p, "alignas") || has_at(t, p, "[[") {
            var d:   usize = 0
            var seen       = false
            while (p < t.size()) && ((!seen) || (d != 0)) {
                var c = t.data()[p]
                if (c == ('(' as u8)) || (c == ('[' as u8)) {
                    d += 1
                    seen = true
                } else if ((c == (')' as u8)) || (c == (']' as u8))) && (d > 0) {
                    d -= 1
                }

                p += 1
            }

            while (p < t.size()) && (t.data()[p] == (' ' as u8)) {
                p += 1
            }
        }

        return p
    }

    /// A line that declares a name the compiler mints (`struct __kairo_V_t {`,
    /// `__kairo_Tag __kairo_tag;`, an anonymous `union {`), by the name it
    /// declares: before its first `(` for a function, else as _var_name_.
    priv static fn _invented_(const t: string) -> bool {
        var u = TextSink::_untemplate_(t)
        if u.starts_with("union {") || u.starts_with("struct {") {
            return true
        }

        var at: usize = 0
        if u.starts_with("struct ") {
            at = 7
        } else if u.starts_with("class ") || u.starts_with("union ") {
            at = 6
        } else if u.starts_with("enum class ") {
            at = 11
        } else if u.starts_with("enum ") {
            at = 5
        }

        if at != 0 {
            return u.subslice(at, u.size() - at).starts_with(
                LowerTargets::reserved_stem(),
            )
        }

        if u.starts_with(LowerTargets::reserved_stem()) {
            return true
        }

        // `T x = __kairo_init_x();` declares x: an `=` before the first `(`
        // is a variable's.
        var p: usize = 0
        while (p < u.size()) && (u.data()[p] != ('(' as u8)) && (u.data()[p] != ('=' as u8)) {
            p += 1
        }

        if (p < u.size()) && (u.data()[p] == ('(' as u8)) {
            var e = p
            while (e > 0) && (u.data()[e - 1] == (' ' as u8)) {
                e -= 1
            }

            var b = e
            while (b > 0) && is_ident_char(u.data()[b - 1]) {
                b -= 1
            }

            return u.subslice(b, e - b).starts_with(
                LowerTargets::reserved_stem(),
            )
        }

        return TextSink::_var_name_(u).starts_with(
            LowerTargets::reserved_stem(),
        )
    }

    /// A forward declaration (`struct S;`, `enum class E : int;`,
    /// `template<class T> struct B;`): a tag, no body, no initializer.
    priv static fn _is_fwd_(const t: string) -> bool {
        var u = TextSink::_untemplate_(t)
        var tag = u.starts_with("struct ")
            || u.starts_with("class ")
            || u.starts_with("union ")
            || u.starts_with("enum ")
        return tag
            && t.ends_with(";")
            && (!TextSink::_has_(t, "("))
            && (!TextSink::_has_(t, "{"))
            && (!TextSink::_has_(t, "="))
    }

    /// `t` without a leading `template<...> ` head (balanced), else `t`;
    /// an explicit specialization's `template<>` is kept.
    priv static fn _untemplate_(const t: string) -> string {
        if (!t.starts_with("template<")) || t.starts_with("template<>") {
            return t.copy()
        }

        var d: usize = 0
        for var i: usize = 8; i < t.size(); ++i {
            if t.data()[i] == ('<' as u8) {
                d += 1
            } else if t.data()[i] == ('>' as u8) {
                d -= 1
                if d == 0 {
                    return TextSink::_trim_(t.subslice(i + 1, t.size() - i - 1))
                }
            }
        }

        return t.copy()
    }

    /// The template an explicit specialization head specializes
    /// (`template<> struct __kairo_niche<E> {` is `__kairo_niche`, and
    /// `template<> inline constexpr bool __kairo_zst_mark<S> = true;` is
    /// `__kairo_zst_mark`), or "".
    priv static fn _spec_name_(const t: string) -> string {
        var u = t.copy()
        if u.starts_with("template<>") {
            u = TextSink::_trim_(u.subslice(10, u.size() - 10))
        } else if u.starts_with("template <>") {
            u = TextSink::_trim_(u.subslice(11, u.size() - 11))
        }

        var at: usize = 0
        var vt        = "inline constexpr bool "
        if u.starts_with("struct ") {
            at = 7
        } else if u.starts_with(vt) {
            at = vt.size()
        } else if u.starts_with("class ") {
            at = 6
        } else if u.starts_with("union ") {
            at = 6
        } else {
            return ""
        }

        var e = at
        while (e < u.size()) && is_ident_char(u.data()[e]) {
            e += 1
        }

        if (e == at) || (e >= u.size()) || (u.data()[e] != ('<' as u8)) {
            return ""
        }

        return u.subslice(at, e - at)
    }

    /// The name a namespace-scope variable or alias line declares
    /// (`using A = B;`, `inline constexpr T N = v;`, `extern T const N;`):
    /// the identifier before its first `=`, `{`, `[` or `;`; else "".
    priv static fn _var_name_(const t: string) -> string {
        if t.starts_with("using ") {
            var e: usize = 6
            while (e < t.size()) && is_ident_char(t.data()[e]) {
                e += 1
            }

            return t.subslice(6, e - 6)
        }

        var stop: usize = 0
        while (stop < t.size())
            && (t.data()[stop] != ('=' as u8))
            && (t.data()[stop] != ('{' as u8))
            && (t.data()[stop] != ('[' as u8))
            && (t.data()[stop] != (';' as u8)) {
            stop += 1
        }

        var e = stop
        while (e > 0) && (t.data()[e - 1] == (' ' as u8)) {
            e -= 1
        }

        var b = e
        while (b > 0) && is_ident_char(t.data()[b - 1]) {
            b -= 1
        }

        if (b == e) || ((t.data()[b] >= ('0' as u8)) && (t.data()[b] <= ('9' as u8))) {
            return ""
        }

        // A function's line can end in a word before its `{` or `;`.
        var name = t.subslice(b, e - b)
        if (name == "noexcept") || (name == "const") || (name == "override") {
            return ""
        }

        return name
    }

    /// A prototype whose text C++ evaluates where it is declared: a
    /// noexcept(), a requires clause, a decltype() other than the size_t
    /// spelling. It may need any earlier declaration, so it moves above none.
    priv static fn _evaluates_(const piece: string) -> bool {
        if TextSink::_has_(piece, "noexcept(") || TextSink::_has_(piece, "requires") {
            return true
        }

        var n: usize = 0
        var z: usize = 0
        for var i: usize = 0; (i + 9) <= piece.size(); ++i {
            if has_at(piece, i, "decltype(") {
                n += 1
                if piece.subslice(i, piece.size() - i).starts_with(
                    "decltype(sizeof(0))",
                ) {
                    z += 1
                }
            }
        }

        return n != z
    }

    priv static fn _trim_(const s: string) -> string {
        var a: usize = 0
        while (a < s.size()) && (s.data()[a] == (' ' as u8)) {
            a += 1
        }

        return s.subslice(a, s.size() - a)
    }

    priv static fn _has_(const s: string, const needle: string) -> bool {
        return find(s, needle, 0) != usize::MAX
    }

    priv fn _flush_pending(self) {
        if self._pending_brk {
            self._pending_brk = false
            self.brk()
        }
    }

    priv fn _word(self, const s: string, tight: bool) {
        self._flush_pending()
        if self._at_line_start {
            for var i: usize = 0; i < self._depth; ++i {
                self._put("    ")
            }

            self._at_line_start = false
        } else if !(tight || self._glue_next) {
            self._put(" ")
        }

        self._glue_next   = false
        self._after_op_kw = false
        self._last_word   = s.copy()
        self._put(s)
    }
}
