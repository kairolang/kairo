/// --- The Kairo Project ------------------ Diagnostic/PrettyConsumer.k --- ///
///
///   ANSI-colored diagnostic consumer.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE.txt
///   SPDX-License-Identifier: Apache-2.0 WITH KAIRO-RUNTIME-EXCEPTION
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh";
ffi "c++" import "llvm/Support/FileSystem.h";
ffi "c++" import "llvm/Support/raw_ostream.h";

import Diagnostic::Diagnostic::*;
import Diagnostic::Consumer::*;
import Location::SourceManager::*;
import Support::TermRenderer::*;
import Support::FileIO::Path::*;

/// ANSI-colored diagnostic consumer.
///
/// Extends \c BasicDiagConsumer with color, bold text, and right-aligned
/// line numbers. Color is automatically disabled when writing to a file or
/// non-tty stream, or when the \c NO_COLOR environment variable is set.
///
/// \c StrikeThrough labels are rendered with Unicode combining strikethrough
/// characters in addition to the \c ~ glyph underline.
///
/// Color can be forced off at any time via \c set_color(false), which zeroes
/// all ANSI escape fields. This cannot be reversed: construct a new consumer
/// if re-enabling is needed.
///
/// \c _sm may be null; source snippets and \c --> lines are omitted when so.
/// Key for grouping diagnostics by file and line.
struct DiagGroupKey {
    pub var file_id: u32;
    pub var line:    u32;

    fn op== (self, other: DiagGroupKey) -> bool {
        return (self.file_id == other.file_id) && (self.line == other.line);
    }

    fn op< (self, other: DiagGroupKey) -> bool {
        if self.file_id != other.file_id { return self.file_id < other.file_id; }
        return self.line < other.line;
    }
}

/// Key for grouping diagnostics by code AND message.
struct DiagCodeMsgKey {
    pub var code: DiagCode;
    pub var msg:  string;
    pub var sev:  DiagSeverity;

    fn op== (self, other: DiagCodeMsgKey) -> bool {
        return (self.code == other.code) && (self.msg == other.msg);
    }
}

/// Entry tracking a caret span for coalesced rendering.
struct CaretSpan {
    pub var start_col: usize;  ///< 0-indexed column start
    pub var end_col:   usize;  ///< 0-indexed column end (exclusive)
    pub var code:      DiagCode;
    pub var sev:       DiagSeverity;
    pub var style:     DiagLabel::Style;
}

/// Group of diagnostics on the same file:line, to be rendered together.
struct DiagGroup {
    pub var key:      DiagGroupKey;
    pub var diags:    vec::<obs::<Diagnostic>>;
    pub var filename: string;
    pub var line_num: u32;
}

/// ANSI-colored diagnostic consumer with same-line coalescing.
///
/// When multiple diagnostics target the same source line, they are merged:
/// - Same code + same message: single header line
/// - Same code + different message: stacked headers with severity label only on first
/// - Different codes: partitioned underline rows with [CODE] suffixes
///
/// Overlapping caret spans use the color of the highest severity diagnostic.
class PrettyDiagConsumer derives DiagConsumer {
    priv var _diags: vec::<obs::<Diagnostic>>;
    priv var _sm:    opt::<SourceManager>;
    priv var _show_context: bool = true;   ///< --diag-show-context: false hides the source snippet
    priv var _ctx_lines:    u32  = 3;      ///< --cmax-diag-context-lines: lines shown up to the caret line; 0 = no limit
    priv var _abs_paths:    bool = false;  ///< --diag-absolute-paths

    // --- ANSI escape codes --------------------------------------------------
    priv var RESET:    string = "\x1b[0m";
    priv var BOLD:     string = "\x1b[1m";
    priv var DIM:      string = "\x1b[2;37m";
    priv var BOLD_RED: string = "\x1b[1;31m";
    priv var RED:      string = "\x1b[31m";
    priv var YELLOW:   string = "\x1b[33m";
    priv var CYAN:     string = "\x1b[36m";
    priv var BLUE:     string = "\x1b[34m";
    priv var MAGENTA:  string = "\x1b[35m";
    priv var WHITE:    string = "\x1b[37m";
    priv var GREEN:    string = "\x1b[32m";
    priv var STRIKE:   string = "\x1b[9m";  ///< strikethrough (SGR 9) for removed text

    // --- Constructors --------------------------------------------------------

    fn PrettyDiagConsumer(self, sm: *SourceManager) {
        self._diags.reserve(32);
        self._sm = sm;
    }

    fn PrettyDiagConsumer(self) {
        self._diags.reserve(32);
        self._sm = &null;
    }

    // --- DiagConsumer interface ----------------------------------------------

    fn handle(self, diag: *Diagnostic) {
        self._diags.push_back(diag);
    }

    /// Hands every buffered diagnostic to \p other and forgets it. The flag
    /// parser reports into this consumer (it is the default one, and the
    /// output format is not known until the flags are parsed); when the
    /// driver then swaps in the basic/json consumer, dropping this buffer
    /// with it lost every parse-time warning under --error-format=basic.
    fn drain_into(self, other: *DiagConsumer) {
        for var i: usize = 0; i < self._diags.size(); ++i { other->handle(self._diags[i]); }
        self._diags.clear();
    }

    fn attach_source_manager(self, sm: *SourceManager) {
        self._sm = sm;
    }

    fn configure(self, show_context: bool, ctx_lines: u32, abs_paths: bool) {
        self._show_context = show_context;
        self._ctx_lines    = ctx_lines;
        self._abs_paths    = abs_paths;
    }

    /// Lines shown BEFORE the caret line. The window is _ctx_lines including
    /// the caret line itself, so 3 (the default) is the two-line lead-in the
    /// renderer always had. 0 is "no limit": everything above the caret.
    priv fn ctx_before(self) -> u32 {
        if self._ctx_lines == 0 { return 0xFFFFFF; }
        return self._ctx_lines - 1;
    }

    /// "<...>" names are synthetic buffers, not files; never join them onto
    /// the cwd.
    priv fn display_path(self, p: string) -> string {
        if (!self._abs_paths) || p.empty() { return p; }
        if p[0] == '<' { return p; }
        return Path(p).full_path();
    }

    fn finalize_to_stderr(self) {
        var color = self.detect_color_stderr();
        // stdout is block-buffered when piped and stderr is not: without
        // this a diagnostic lands in the middle of a dump line under 2>&1.
        libcxx::fflush(stdout);
        var out = self.render_all(color);
        std::eprint("");
        std::eprint(out);
    }

    fn finalize_to_stdout(self) {
        var color = self.detect_color_stdout();
        var out = self.render_all(color);
        std::print("", std::endl(""));
        std::print(out, std::endl(""));
    }

    fn finalize_to_file(self, path: string) {
        // render_all coalesces across the whole set, so the text exists only
        // once it is complete; it goes out in one write. OF_None: binary, as the bytes are
        // already UTF-8, nothing to translate.
        var out = self.render_all(false);
        var ec: libcxx::error_code;
        var f = llvm::raw_fd_ostream(sref(path), ec, llvm::sys::fs::OF_None);
        if ec { return; }
        f.write(out.c_str(), out.size());
    }

    fn finalize_to_string(self) -> string {
        return self.render_all(false);
    }

    fn set_color(self, enable: bool) {
        if !enable {
            self.RESET    = "";
            self.BOLD     = "";
            self.DIM      = "";
            self.BOLD_RED = "";
            self.RED      = "";
            self.YELLOW   = "";
            self.CYAN     = "";
            self.BLUE     = "";
            self.MAGENTA  = "";
            self.WHITE    = "";
            self.GREEN    = "";
            self.STRIKE   = "";
        }
    }

    // --- Coalescing & Rendering ----------------------------------------------

    priv fn render_all_uncoalesced(self, color: bool) -> string {
        var out: string;
        for var i: usize = 0; i < self._diags.size(); ++i {
            out += self.render_single(self._diags[i], color, "");
        }
        return out;
    }

    /// Returns numeric priority for severity (lower = more severe).
    priv fn severity_priority(self, sev: DiagSeverity) -> u8 {
        switch sev {
        case DiagSeverity::Fatal   { return 0; }
        case DiagSeverity::Error   { return 1; }
        case DiagSeverity::Warning { return 2; }
        case DiagSeverity::Note    { return 3; }
        case DiagSeverity::Remark  { return 4; }
        case DiagSeverity::Debug   { return 5; }
        case DiagSeverity::Verbose { return 6; }
        case DiagSeverity::Ignored { return 7; }
        default                    { return 8; }
        }
    }

    /// Returns the fixed-width severity label (padded to 7 chars for alignment).
    priv fn severity_label_padded(self, sev: DiagSeverity) -> string {
        switch sev {
        case DiagSeverity::Fatal   { return "fatal"; }
        case DiagSeverity::Error   { return "error"; }
        case DiagSeverity::Warning { return "warning"; }
        case DiagSeverity::Note    { return "note"; }
        case DiagSeverity::Remark  { return "remark"; }
        case DiagSeverity::Debug   { return "debug"; }
        case DiagSeverity::Verbose { return "verbose"; }
        case DiagSeverity::Ignored { return "ignored"; }
        default                    { return "unknown"; }
        }
    }

    priv fn severity_label_raw(self, sev: DiagSeverity) -> string {
        switch sev {
        case DiagSeverity::Fatal   { return "fatal"; }
        case DiagSeverity::Error   { return "error"; }
        case DiagSeverity::Warning { return "warning"; }
        case DiagSeverity::Note    { return "note"; }
        case DiagSeverity::Remark  { return "remark"; }
        case DiagSeverity::Debug   { return "debug"; }
        case DiagSeverity::Verbose { return "verbose"; }
        case DiagSeverity::Ignored { return "ignored"; }
        default                    { return "unknown"; }
        }
    }
    
    priv fn render_all(self, color: bool) -> string {
        if self._sm == &null {
            return self.render_all_uncoalesced(color);
        }

        var sm = self._sm;
        var groups: vec::<DiagGroup>;

        for var i: usize = 0; i < self._diags.size(); ++i {
            var diag = self._diags[i];
            if (!diag->has_loc) {
                var g: DiagGroup;
                g.key.file_id = 0xFFFFFFFF;
                g.key.line    = static_cast::<u32>(i);
                g.diags.push_back(diag);
                g.filename = "";
                g.line_num = 0;
                groups.push_back(g);
                continue;
            }

            var loc_info = sm->get_line_col(diag->loc);
            var res      = sm->resolve(diag->loc);
            var key: DiagGroupKey;
            key.file_id = res.fid;
            key.line    = loc_info.line;

            var found: isize = -1;
            for var j: usize = 0; j < groups.size(); ++j {
                if groups[j].key == key {
                    found = static_cast::<isize>(j);
                    break;
                }
            }

            if found >= 0 {
                groups[static_cast::<usize>(found)].diags.push_back(diag);
            } else {
                var g: DiagGroup;
                g.key      = key;
                g.filename = self.display_path(sm->get_filename(diag->loc));
                g.line_num = loc_info.line;
                g.diags.push_back(diag);
                groups.push_back(g);
            }
        }

        var out: string;
        for var i: usize = 0; i < groups.size(); ++i {
            out += self.render_group(groups[i], sm, color);
        }

        return out;
    }

    /// Codes render on standalone diagnostics regardless of severity: a
    /// top-level note is independently suppressible and greppable. Children are
    /// supporting evidence for their parent and have no independent existence,
    /// so a code there is noise.
    priv fn code_prefix(self, code: DiagCode, sev: DiagSeverity, color: bool, is_child: bool) -> string {
        if is_child { return ""; }
        if color {
            return f"{self.severity_color(sev)}[{(code) as string}]{RESET} ";
        }
        return f"[{(code) as string}] ";
    }

    /// Fix-it message lines and deduped child notes of a group; shared by the
    /// snippet and the snippet-less (--diag-show-context=false) renderings.
    priv fn render_group_tail(self, group: ref!(DiagGroup), color: bool) -> string {
        const var NL = "\n";
        var out: string;
        // --- Fix-its: the edit is already shown inline on the primary line;
        // here we only print the trailing "> fix: <message>" line.
        for var i: usize = 0; i < group.diags.size(); ++i {
            var diag = group.diags[i];
            for var j: usize = 0; j < diag->fixits.size(); ++j {
                var fi      = diag->fixits[j];
                var fix_pfx = ( f"{BOLD}{CYAN}fix{RESET}" ) if ( color ) else ( "fix" );
                out += f" > {fix_pfx}: {fi.message}" + NL;
            }
        }

        // --- Children (deduped: identical child notes render once) --------------
        var seen_children: vec::<string>;
        for var i: usize = 0; i < group.diags.size(); ++i {
            var diag = group.diags[i];
            for var j: usize = 0; j < diag->children.size(); ++j {
                var c = diag->children[j];

                var key = f"{(c->code) as string}|{c->message}|{c->loc.id}";

                var dup = false;
                for var k: usize = 0; k < seen_children.size(); ++k {
                    if seen_children[k] == key { dup = true; break; }
                }
                if dup { continue; }

                seen_children.push_back(key);
                out += self.render_single(c, color, "    ", true);
            }
        }

        return out;
    }

    priv fn render_group(self, group: ref!(DiagGroup), sm: *SourceManager, color: bool) -> string {
        const var NL = "\n";
        var out: string;
        var renderer = TermRenderer(color, 80);

        if group.key.file_id == 0xFFFFFFFF {
            for var i: usize = 0; i < group.diags.size(); ++i {
                out += self.render_single(group.diags[i], color, "");
            }
            return out;
        }

        // Determine the highest severity present in the group
        var highest_sev = DiagSeverity::Ignored;
        for var i: usize = 0; i < group.diags.size(); ++i {
            var sev = group.diags[i]->code.severity();
            if self.severity_priority(sev) < self.severity_priority(highest_sev) {
                highest_sev = sev;
            }
        }

        var sev_name = self.severity_label_raw(highest_sev);
        var sev_col  = self.severity_color(highest_sev);
        var sev_str  = (f"{sev_col}{BOLD}{sev_name}{RESET}") if color else sev_name;

        // Context window properties
        var ctx_before: u32 = self.ctx_before();
        var ctx_after:  u32 = 0;
        var first_line = (group.line_num - ctx_before) if (group.line_num > ctx_before) else 1;

        // Skip leading blank lines in context window
        while first_line < group.line_num {
            var text = sm->get_line_text(group.key.file_id, first_line);
            if self.is_line_blank(text) {
                first_line += 1;
            } else {
                break;
            }
        }

        var last_line = group.line_num + ctx_after;
        var max_num_len: usize = f"{last_line}".length();

        // Calculate unified indentation padding so gutter pipe aligns below '@'
        var left_pad = sev_name.length();
        if max_num_len > left_pad {
            left_pad = max_num_len;
        }

        var pad_len = left_pad - sev_name.length();
        var header_pad = string(' ', pad_len);

        // Header format: "severity @ filename:line"
        out += f"{sev_str}{header_pad} @ {group.filename}:{group.line_num}" + NL;

        // No snippet: one "[CODE] message" line per diagnostic, in place of the
        // caret rows that normally carry the message.
        if !self._show_context {
            for var i: usize = 0; i < group.diags.size(); ++i {
                var nd = group.diags[i];
                out += "  " + self.code_prefix(nd->code, nd->code.severity(), color, false) + nd->message + NL;
            }
            out += self.render_group_tail(group, color);
            return out + NL;
        }

        // --- Build caret spans -------------------------------------------------

        var first_diag = group.diags[0];
        var line_text  = sm->get_full_line(first_diag->loc);
        var lang       = self.snippet_lang(group.filename);

        var spans: vec::<CaretSpan>;
        var span_text: vec::<string>;

        for var i: usize = 0; i < group.diags.size(); ++i {
            var diag = group.diags[i];
            var dsev = diag->code.severity();

            var default_text = (f"{self.severity_color(dsev)}[{(diag->code) as string}]{RESET} ")
                                if color else f"[{(diag->code) as string}] ";
            default_text += diag->message;

            var emitted_any = false;

            for var li: usize = 0; li < diag->labels.size(); ++li {
                var label = diag->labels[li];
                if label.range.is_invalid() { continue; }

                var start_lc = sm->get_line_col(label.range.start);
                var end_lc   = sm->get_line_col(label.range.end);
                if start_lc.line != group.line_num { continue; }

                var span: CaretSpan;
                span.start_col = start_lc.column;
                span.end_col   = end_lc.column;
                span.code      = diag->code;
                span.sev       = dsev;
                span.style     = label.style;

                var ltext: string = label.text;
                if (ltext.length() == 0) && (!emitted_any) { ltext = default_text; }
                emitted_any = true;

                if span.start_col > 0 { span.start_col -= 1; }
                if span.end_col   > 0 { span.end_col   -= 1; }
                if span.end_col <= span.start_col { span.end_col = span.start_col + 1; }
                if span.start_col > line_text.length() { span.start_col = line_text.length(); }
                if span.end_col   > line_text.length() { span.end_col   = line_text.length(); }

                spans.push_back(span);
                span_text.push_back(ltext);
            }

            if !emitted_any {
                // no label on this line: fall back to the diag loc itself
                var loc_info = sm->get_line_col(diag->loc);
                var span: CaretSpan;
                span.start_col = loc_info.column;
                span.end_col   = loc_info.column + 1;   // was +4 magic width
                span.code      = diag->code;
                span.sev       = dsev;
                span.style     = DiagLabel::Style::Primary;
                if span.start_col > 0 { span.start_col -= 1; }
                if span.end_col   > 0 { span.end_col   -= 1; }
                if span.end_col <= span.start_col { span.end_col = span.start_col + 1; }
                if span.start_col > line_text.length() { span.start_col = line_text.length(); }
                if span.end_col   > line_text.length() { span.end_col   = line_text.length(); }
                spans.push_back(span);
                span_text.push_back(default_text);
            }
        }

        // Sort spans (and their labels) by start column, left to right
        for var i: usize = 1; i < spans.size(); ++i {
            var key_span = spans[i];
            var key_text = span_text[i];
            var j: isize = static_cast::<isize>(i) - 1;
            while (j >= 0) && (spans[static_cast::<usize>(j)].start_col > key_span.start_col) {
                spans[static_cast::<usize>(j + 1)]     = spans[static_cast::<usize>(j)];
                span_text[static_cast::<usize>(j + 1)] = span_text[static_cast::<usize>(j)];
                j -= 1;
            }
            spans[static_cast::<usize>(j + 1)]     = key_span;
            span_text[static_cast::<usize>(j + 1)] = key_text;
        }

        // Find a fix-it anchored on the primary line. If present, the fix is
        // rendered IN PLACE: the primary source line shows the edited text
        // (removed span struck red, inserted text green, rest syntax-
        // highlighted) and the caret row carries '-'/'+' change markers at the
        // edit columns. Caret, label-message rows, and every other line render
        // exactly as they would without a fix-it.
        var has_primary_fix: bool = false;
        var primary_fix: FixIt;
        for var di: usize = 0; di < group.diags.size(); ++di {
            var dg = group.diags[di];
            for var fj: usize = 0; fj < dg->fixits.size(); ++fj {
                var pf = dg->fixits[fj];
                if pf.range.is_valid()
                        && (sm->get_line_col(pf.range.start).line == group.line_num) {
                    primary_fix     = pf;
                    has_primary_fix = true;
                }
            }
        }

        // Fix-it geometry, 0-based columns clamped to the primary line.
        var fix_start_col: usize = 0;
        var fix_mid_len:   usize = 0;  ///< removed span width ('-' markers)
        var fix_ins_len:   usize = 0;  ///< inserted text width ('+' markers)
        if has_primary_fix {
            fix_start_col  = sm->get_line_col(primary_fix.range.start).column;
            var f_end_col  = sm->get_line_col(primary_fix.range.end).column;
            if fix_start_col > 0 { fix_start_col -= 1; }
            if f_end_col     > 0 { f_end_col     -= 1; }
            if fix_start_col > line_text.length() { fix_start_col = line_text.length(); }
            if f_end_col     > line_text.length() { f_end_col     = line_text.length(); }
            if f_end_col     < fix_start_col      { f_end_col     = fix_start_col;      }
            fix_mid_len = f_end_col - fix_start_col;
            fix_ins_len = primary_fix.replacement.length();

            // The fixed line keeps the removed text (struck) AND adds the
            // inserted text, so every column past the edit moves right by
            // the insert width. Shift labels there, or a label after an
            // insert (`fn f(self) const` -> strike on const) lands under
            // the wrong token.
            var edit_end = fix_start_col + fix_mid_len;
            for var s: usize = 0; s < spans.size(); ++s {
                if spans[s].start_col >= edit_end {
                    spans[s].start_col += fix_ins_len;
                    spans[s].end_col   += fix_ins_len;
                }
            }
        }

        // Per-column severity map (for overlap coloring on the caret row)
        var max_col: usize = 0;
        for var s: usize = 0; s < spans.size(); ++s {
            if spans[s].end_col > max_col { max_col = spans[s].end_col; }
        }

        var col_sev:   vec::<DiagSeverity>;
        var col_style: vec::<DiagLabel::Style>;
        col_sev.resize(max_col + 1, DiagSeverity::Ignored);
        col_style.resize(max_col + 1, DiagLabel::Style::Primary);

        for var s: usize = 0; s < spans.size(); ++s {
            var span = spans[s];
            for var col: usize = span.start_col; col < span.end_col; ++col {
                if self.severity_priority(span.sev) < self.severity_priority(col_sev[col]) {
                    col_sev[col]   = span.sev;
                    col_style[col] = span.style;
                }
            }
        }

        var pipe         = ( f"{BOLD}{WHITE}|{RESET}" ) if ( color ) else ( "|" );
        var line_col_esc = ( f"{BOLD}{WHITE}"        ) if ( color ) else ( ""  );
        var reset_esc    = ( RESET                   ) if ( color ) else ( ""  );

        // Gutter aligned precisely to left_pad
        var conn_gutter = f"{string(' ', left_pad)} {pipe} ";

        for var ln: u32 = first_line; ln <= last_line; ++ln {
            var text    = sm->get_line_text(group.key.file_id, ln);
            var num_str = f"{ln}";
            var npad    = string(' ', left_pad - num_str.length());
            var prefix  = f"{npad}{line_col_esc}{num_str} {pipe} {reset_esc}";

            if (ln == group.line_num) && has_primary_fix {
                out += prefix + self.render_fixed_line(
                    renderer, line_text, fix_start_col, fix_mid_len,
                    primary_fix.replacement, color, lang) + NL;
            } else {
                out += prefix + renderer.highlight_snippet(text, lang) + NL;
            }

            if ln != group.line_num { continue; }

            // === Caret row: ^^^ per span + fix-it change markers ==============
            // Column-addressed so fix markers can overlay carets: '-' (red)
            // over removed columns, '+' (green) under inserted text, both in
            // fixed-line coordinates.
            var fix_end_col: usize = fix_start_col + fix_mid_len + fix_ins_len;
            var row_cols:    usize = max_col;
            if has_primary_fix && (fix_end_col > row_cols) { row_cols = fix_end_col; }

            var row_glyph: vec::<char>;
            var row_color: vec::<string>;
            row_glyph.resize(row_cols, ' ');
            row_color.resize(row_cols, string());

            for var s: usize = 0; s < spans.size(); ++s {
                var span  = spans[s];
                var glyph = self.label_char(span.style);
                for var c: usize = span.start_col; c < span.end_col; ++c {
                    row_glyph[c] = glyph;
                    row_color[c] = self.severity_color(col_sev[c]);
                }
            }

            if has_primary_fix {
                var mc: usize = fix_start_col;
                for var c: usize = 0; c < fix_mid_len; ++c {
                    row_glyph[mc] = '-';
                    row_color[mc] = RED;
                    mc += 1;
                }
                for var c: usize = 0; c < fix_ins_len; ++c {
                    row_glyph[mc] = '+';
                    row_color[mc] = GREEN;
                    mc += 1;
                }
            }

            var caret_row: string;
            for var c: usize = 0; c < row_cols; ++c {
                if row_glyph[c] == ' ' {
                    caret_row += ' ';
                    continue;
                }
                // One glyph byte, appended: string(ch, 1) is the (char, count) repeat
                // repeat ctor, which the migration misread as (pointer, length) (P410).
                var mark = string();
                mark.push_back(row_glyph[c]);
                if color {
                    var mcol = row_color[c];
                    caret_row += f"{mcol}{mark}{RESET}";
                } else {
                    caret_row += mark;
                }
            }
            out += conn_gutter + caret_row + NL;

            // === Stacked label rows ===========================================
            var active_spans: vec::<CaretSpan>;
            var active_texts: vec::<string>;
            for var s: usize = 0; s < spans.size(); ++s {
                if span_text[s].length() > 0 {
                    active_spans.push_back(spans[s]);
                    active_texts.push_back(span_text[s]);
                }
            }

            var n_active = active_spans.size();

            // Print one label per row, from rightmost span to leftmost.
            for var r: isize = static_cast::<isize>(n_active) - 1; r >= 0; r -= 1 {
                var ri = static_cast::<usize>(r);
                var msg_anchor = active_spans[ri].start_col;

                var row: string;
                var col: usize = 0;

                // connectors for spans strictly to the LEFT of this row's message
                for var s: usize = 0; s < ri; ++s {
                    var anchor = active_spans[s].start_col;
                    if anchor >= msg_anchor { continue; }
                    if anchor < col         { continue; }
                    row += string(' ', anchor - col);
                    if color {
                        var ce = self.severity_color(active_spans[s].sev);
                        row += f"{ce}|{RESET}";
                    } else {
                        row += "|";
                    }
                    col = anchor + 1;
                }

                // the message, always padded to its own anchor
                if msg_anchor > col { row += string(' ', msg_anchor - col); }
                var msg = active_texts[ri];
                row += (f"{RESET}{msg}") if color else msg;

                out += conn_gutter + row + NL;
            }
        }

        out += self.render_group_tail(group, color);

        return out + NL;
    }

    priv fn render_single(self, diag: *Diagnostic, color: bool, indent: string, is_child: bool = false) -> string {
        const var NL = "\n";
        var out: string;

        var sev      = diag->code.severity();
        var sev_name = self.severity_label_raw(sev);
        var sev_col  = self.severity_color(sev);
        var sev_str  = (f"{sev_col}{BOLD}{sev_name}{RESET}") if (color) else sev_name;

        if (!diag->has_loc) || (self._sm == &null) {
            if is_child {
                out += indent + f"{sev_str}: {diag->message}" + NL;
            } else {
                var the_code = diag->code;
                var code_str = (sev_col + ((the_code) as string) + RESET) if (color) else ((the_code) as string);
                out += indent + f"{sev_str} [{code_str}]: {diag->message}" + NL;
            }

            for var i: usize = 0; i < diag->fixits.size(); ++i {
                var fi      = diag->fixits[i];
                var fix_pfx = ( f"{BOLD}{CYAN}fix{RESET}" ) if ( color ) else ( "fix" );
                out += indent + f"  > {fix_pfx}: {fi.message}" + NL;
            }

            for var i: usize = 0; i < diag->children.size(); ++i {
                out += self.render_single(diag->children[i], color, indent + "    ", true);
            }

            return out;
        }

        var sm       = self._sm;
        var loc_info = sm->get_line_col(diag->loc);
        var filename = self.display_path(sm->get_filename(diag->loc));

        // Find the maximum line width in the target labels to calculate padding
        var max_num_len = f"{loc_info.line}".length();
        var temp_labels: vec::<DiagLabel>;

        if diag->labels.size() > 0 {
            for var i: usize = 0; i < diag->labels.size(); ++i {
                temp_labels.push_back(diag->labels[i]);
                var l_line = sm->get_line_col(diag->labels[i].range.start).line;
                var l_len = f"{l_line}".length();
                if l_len > max_num_len { max_num_len = l_len; }
            }

            // The message is on the Diagnostic, not the label. If no label carries
            // text, attach it to the first primary one or it is never rendered.
            var has_text = false;
            for var i: usize = 0; i < temp_labels.size(); ++i {
                if temp_labels[i].text.length() > 0 { has_text = true; break; }
            }
            if !has_text {
                temp_labels[0].text = self.code_prefix(diag->code, sev, color, is_child) + diag->message;
            }
        } else {
            var label: DiagLabel;
            label.range.start = diag->loc;
            label.range.end   = diag->loc;
            label.style       = DiagLabel::Style::Primary;
            label.text        = self.code_prefix(diag->code, sev, color, is_child) + diag->message;
            temp_labels.push_back(label);
        }

        var sev_len = sev_name.length();
        var left_pad = sev_len;
        if max_num_len > left_pad {
            left_pad = max_num_len;
        }

        var pad_len = left_pad - sev_len;
        var header_pad = string(' ', pad_len);

        out += indent + f"{sev_str}{header_pad} @ {filename}:{loc_info.line}" + NL;

        // Render the source context snippet and label lines. With the snippet
        // hidden the message still has to appear: it normally rides on a label.
        if self._show_context {
            out += self.render_labels(temp_labels, sm, indent, sev_col, color, left_pad);
        } else {
            out += indent + "  " + self.code_prefix(diag->code, sev, color, is_child) + diag->message + NL;
        }

        for var i: usize = 0; i < diag->fixits.size(); ++i {
            var fi      = diag->fixits[i];
            var fix_pfx = ( f"{BOLD}{CYAN}fix{RESET}" ) if ( color ) else ( "fix" );
            out += indent + f"  > {fix_pfx}: {fi.message}" + NL;
        }

        for var i: usize = 0; i < diag->children.size(); ++i {
            out += self.render_single(diag->children[i], color, indent + "    ", true);
        }

        return out;
    }

    priv fn render_labels(
        self,
        labels:   ref!(vec::<DiagLabel>),
        sm:       *SourceManager,
        indent:   string,
        sev_col:  string,
        color:    bool,
        left_pad: usize
    ) -> string {
        const var NL = "\n";
        var out: string;

        var pipe = ( f"{BOLD}{WHITE}|{RESET}" ) if ( color ) else ( "|" );
        var renderer = TermRenderer(color, 80);

        var order: vec::<usize>;
        order.reserve(labels.size());
        for var i: usize = 0; i < labels.size(); ++i {
            order.push_back(i);
        }

        for var i: usize = 1; i < order.size(); ++i {
            var key      = order[i];
            var key_line = sm->get_line_col(labels[key].range.start).line;
            var j: isize = static_cast::<isize>(i) - 1;
            while j >= 0 {
                var cmp_line = sm->get_line_col(labels[order[static_cast::<usize>(j)]].range.start).line;
                if cmp_line <= key_line { break; }
                order[static_cast::<usize>(j + 1)] = order[static_cast::<usize>(j)];
                j -= 1;
            }
            order[static_cast::<usize>(j + 1)] = key;
        }

        for var i: usize = 0; i < order.size(); ++i {
            var label     = labels[order[i]];
            if label.range.is_invalid() { continue; }

            var start_lc  = sm->get_line_col(label.range.start);
            var end_lc    = sm->get_line_col(label.range.end);
            var line_text = sm->get_full_line(label.range.start);

            var glyph_col  = ((sev_col) if (label.style == DiagLabel::Style::Primary) else (DIM))
                if color else "";

            var line_num_str = f"{start_lc.line}";
            var pad_count    = left_pad - line_num_str.length();
            var num_pad      = string(' ', pad_count);
            var line_col     = ( f"{BOLD}{WHITE}" ) if ( color ) else ( "" );
            var reset_col    = ( RESET            ) if ( color ) else ( "" );

            var prefix_vis = f"{indent}{num_pad}{line_col}{line_num_str} {pipe} {reset_col}";

            // --- leading context window (same policy as render_group) ---------
            var ctx_before: u32 = self.ctx_before();
            var res  = sm->resolve(label.range.start);
            var fid  = res.fid;
            var lang = self.snippet_lang(sm->get_filename(label.range.start));
            var first_line = (start_lc.line - ctx_before) if (start_lc.line > ctx_before) else 1;

            while first_line < start_lc.line {
                var t = sm->get_line_text(fid, first_line);
                if self.is_line_blank(t) { first_line += 1; } else { break; }
            }

            for var ln: u32 = first_line; ln < start_lc.line; ++ln {
                var t       = sm->get_line_text(fid, ln);
                var num_str = f"{ln}";
                var npad    = string(' ', left_pad - num_str.length());
                out += f"{indent}{npad}{line_col}{num_str} {pipe} {reset_col}"
                     + renderer.highlight_snippet(t, lang) + NL;
            }
            // ------------------------------------------------------------------

            out += prefix_vis + renderer.highlight_snippet(line_text, lang) + NL;

            // The caret row keeps the gutter rail, exactly like render_group's
            // conn_gutter. Padding with a plain blank run the width of the
            // line-number prefix leaves note carets floating with no '|'
            // under the source line.
            var pad       = f"{indent}{string(' ', left_pad)} {pipe} ";
            var start_col = start_lc.column;
            var end_col   = end_lc.column;

            if start_col > 0 { start_col -= 1; }
            if end_col   > 0 { end_col   -= 1; }

            if start_col > line_text.length() { start_col = line_text.length(); }
            if end_col   > line_text.length() { end_col   = line_text.length(); }
            if end_col   <= start_col         { end_col   = start_col + 1;      }

            var glyph     = self.label_char(label.style);
            var underline = string(' ', start_col) + string(glyph, end_col - start_col);

            out += pad + ( f"{glyph_col}{underline}{RESET}" if color else underline );

            if label.text.length() > 0 {
                out += " " + label.text;
            }

            out += NL;
        }

        return out;
    }

    // --- Helpers -------------------------------------------------------------

    /// The highlighter language for a snippet of \p path: its extension, so
    /// a C/C++ input (or a header a clang note points into) is coloured as
    /// what it is. An extensionless file under an include directory is a
    /// C++ standard header (<string>, <vector>); anything else without an
    /// extension, a virtual buffer included, stays Kairo.
    priv fn snippet_lang(self, path: string) -> string {
        var ext = Path::extension_of(path);
        if ext.length() > 1 { return ext.subslice(1, ext.length() - 1); }
        var inc = "/include/";
        if sref(path).contains(sref(inc)) { return "c++"; }
        return "kairo";
    }

    /// Renders the primary source line WITH its fix-it applied inline:
    ///
    ///   head (highlighted) + removed span (red, struck) +
    ///   inserted text (green) + tail (highlighted)
    ///
    /// Add has an empty removed span; Remove has an empty insertion; Replace
    /// has both. The change markers ('-'/'+') live on the caret row, not here.
    ///
    /// head/mid/tail are rebuilt char-by-char from the source line rather than
    /// via string(raw_string().substr(...)) rewrapping identical construction
    /// to SourceManager::get_text, so the highlighter's tokenizer sees exactly
    /// the same kind of string as any normal source line.
    priv fn render_fixed_line(self, renderer: ref!(TermRenderer), line_text: string,
                              start_col: usize, mid_len: usize, ins: string,
                              color: bool, lang: string) -> string {
        var head: string;
        var mid:  string;
        var tail: string;
        head.reserve(start_col);
        for var i: usize = 0; i < start_col; ++i {
            head.push_back(line_text[i]);
        }
        for var i: usize = start_col; i < start_col + mid_len; ++i {
            mid.push_back(line_text[i]);
        }
        for var i: usize = start_col + mid_len; i < line_text.length(); ++i {
            tail.push_back(line_text[i]);
        }

        var head_hl = renderer.highlight_snippet(head, lang);
        var tail_hl = renderer.highlight_snippet(tail, lang);
        var del_vis = ( f"{RED}{STRIKE}{mid}{RESET}" ) if ( color ) else ( mid );
        var ins_vis = ( f"{GREEN}{ins}{RESET}" )       if ( color ) else ( ins );

        if mid.length() == 0 { del_vis = ""; }
        if ins.length() == 0 { ins_vis = ""; }

        return head_hl + del_vis + ins_vis + tail_hl;
    }

    priv fn severity_color(self, sev: DiagSeverity) -> string {
        switch sev {
        case DiagSeverity::Fatal   { return BOLD_RED; }
        case DiagSeverity::Error   { return RED;      }
        case DiagSeverity::Warning { return YELLOW;   }
        case DiagSeverity::Note    { return CYAN;     }
        case DiagSeverity::Remark  { return BLUE;     }
        case DiagSeverity::Debug   { return MAGENTA;  }
        case DiagSeverity::Verbose { return DIM;      }
        case DiagSeverity::Ignored { return DIM;      }
        default                    { return "";       }
        }
    }

    priv fn severity_string(self, sev: DiagSeverity, color: bool) -> string {
        var label: string = self.severity_label_raw(sev);
        if !color { return label; }
        return f"{self.severity_color(sev)}{BOLD}{label}{RESET}";
    }

    priv fn label_char(self, style: DiagLabel::Style) -> char {
        switch style {
        case DiagLabel::Style::Primary       { return '^'; }
        case DiagLabel::Style::Secondary     { return '+'; }
        case DiagLabel::Style::Highlight     { return '-'; }
        case DiagLabel::Style::StrikeThrough { return '~'; }
        default                              { return '?'; }
        }
    }

    priv fn is_line_blank(self, s: string) -> bool {
        for var i: usize = 0; i < s.length(); ++i {
            var c = s[i];
            if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
                return false;
            }
        }
        return true;
    }

    priv fn detect_color_stdout(self) -> bool {
        if libcxx::getenv(r"NO_COLOR") { return false; }
        if !(isatty(fileno(stdout)))   { return false; }
        return true;
    }

    priv fn detect_color_stderr(self) -> bool {
        if libcxx::getenv(r"NO_COLOR") { return false; }
        if !(isatty(fileno(stderr)))   { return false; }
        return true;
    }
}