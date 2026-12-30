/// --- The Kairo Project ---------------- Diagnostic/ClangDiagAdapter.k --- ///
///
///   Adapter: clang::DiagnosticConsumer -> DiagEngine/BufferedDiagSink.
///   Translates backend diagnostics into Kairo Diagnostic objects so
///   PrettyDiagConsumer / BasicDiagConsumer render them identically to
///   frontend diagnostics. Renderers stay clang-unaware.
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticAST.h" // note_constexpr_var_init_unknown
ffi "c++" import "clang/Basic/DiagnosticIDs.h"
ffi "c++" import "clang/Basic/DiagnosticSema.h" // err_access*
ffi "c++" import "clang/Basic/DiagnosticSerialization.h" // err_fe_ast_file_modified
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "clang/Lex/Lexer.h"
ffi "c++" import "vector"

import AST::LangItems::LowerTargets
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_for_cxx,
    builtin_info,
}
import Config::ResourceLayout::ResourceLayout
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::ClangDiagLookup::clang_diag_number
import Diagnostic::Code::{
    DiagCode,
    take_instance_diag,
}
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::{
    cxx_body_copies,
    named_declared_here,
    type_declared_here,
}
import Diagnostic::Registry::{
    Diag,
    DiagID,
}
import Diagnostic::Severity::DiagSeverity
import Interop::Clang::ClangLocMap::ClangLocMap
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Native::ClangDiag::{
    CopyDeletedBy,
    CopyFault,
    clang_ctor_source,
    clang_deleted_copy_of,
    clang_diag_copy_fault,
    clang_diag_function,
    clang_diag_mutable_copy,
    clang_diag_names_namespace,
    clang_diag_not_asked,
    clang_diag_off_by_default,
    clang_diag_returns_c_record,
    clang_names_record,
    clang_param_of_record,
    clang_record_copies_itself,
}
import Support::Ascii::{
    find,
    find_word,
    has_at,
    has_word,
    is_ident_char,
    utf8_next,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr

/// A clang fix-it edit of the Kairo source: `at` replaced by `text`
/// ("" removes it).
pub struct ClangFixEdit {
    pub var at:   SourceRange = SourceRange::invalid()
    pub var text: string      = ""
}

/// A note clang reported after the group's primary.
pub struct ClangNote {
    pub var at:    SourceRange = SourceRange::invalid()
    pub var msg:   string      = ""
    pub var frame: bool        = false ///< an instantiation-context note (ClangDiagAdapter::_is_frame)
    /// A frame's function: where it is declared, and which of its
    /// parameters takes the group's record that cannot be copied
    /// (ClangDiagGroup::nocopy_rd), u32::MAX for none or not known yet.
    pub var callee_at: SourceRange = SourceRange::invalid()
    pub var arg_index: u32         = u32::MAX
}

/// One clang primary and its notes, collected by ClangDiagAdapter until the
/// group is whole (see ClangDiagAdapter::_g).
pub class ClangDiagGroup {
    pub var on:    bool           = false
    pub var ours:  bool           = false ///< a Kairo diagnostic of one instance (take_instance_diag)
    pub var stays: bool           = false ///< Diagnostic::stays_warning
    pub var code:  DiagCode       = DiagCode(Diag::CL(1, DiagSeverity::Error))
    pub var at:    SourceRange    = SourceRange::invalid()
    pub var msg:   string         = ""
    pub var hl:    [SourceRange] ///< highlighted ranges
    pub var fixes: [ClangFixEdit]
    pub var notes: [ClangNote]
    /// A record of the group that copies only from a non-const lvalue
    /// (clang_diag_mutable_copy): its name, the record whose copy
    /// constructor forces that and the field leading to it ("" for its
    /// own), that constructor's source parameter, and where both are.
    pub var why_rec:      string      = ""
    pub var why_ctor_rec: string      = ""
    pub var why_field:    string      = ""
    pub var why_param:    string      = ""
    pub var why_ctor_at:  SourceRange = SourceRange::invalid()
    pub var why_param_at: SourceRange = SourceRange::invalid()
    /// Some text of the group is about building or copying a value, so the
    /// record above is the cause, not a bystander named in a frame.
    pub var about_copy: bool = false
    /// A Kairo record of the group that has no copy from a const object
    /// (CopyFault::Deleted): the record, read only while clang reports the
    /// group (the AST may be gone at the flush); its qualified C++ name and
    /// Kairo name; what deletes its copy; where it is declared; and whether
    /// `.copy()` makes the copy instead.
    pub var nocopy_rd:   unsafe *const clang::CXXRecordDecl = &null
    pub var nocopy_qual: string                             = ""
    pub var nocopy_name: string                             = ""
    pub var nocopy_by:   CopyDeletedBy                      = CopyDeletedBy::Declared
    pub var nocopy_at:   SourceRange = SourceRange::invalid()
    pub var nocopy_self: bool        = false
    /// The record clang's text says it could not copy ("call to deleted
    /// constructor of 'X'"), as clang names it.
    pub var nocopy_said: string = ""
    /// A Kairo record of the group with a constructor that is not public
    /// (CopyFault::PrivateCtor): its qualified C++ name and where that
    /// constructor is declared.
    pub var hidden_qual: string      = ""
    pub var hidden_at:   SourceRange = SourceRange::invalid()
    /// The name of a Kairo `eval` constant or field the group could not read
    /// because it is not compiled yet, "" for none.
    pub var unready_name: string = ""
    /// Where unready_name is declared.
    pub var unready_at: SourceRange = SourceRange::invalid()
    /// The function that reads it when the group's place only calls that
    /// function, "" when the read is at the place itself.
    pub var unready_by: string = ""

    fn ClangDiagGroup(self) { }

    fn reset(self) {
        self.on   = false
        self.ours = false
        self.at   = SourceRange::invalid()
        self.msg  = ""
        self.hl.clear()
        self.fixes.clear()
        self.notes.clear()
        self.why_rec      = ""
        self.why_ctor_rec = ""
        self.why_field    = ""
        self.why_param    = ""
        self.why_ctor_at  = SourceRange::invalid()
        self.why_param_at = SourceRange::invalid()
        self.about_copy   = false
        self.nocopy_rd    = &null
        self.nocopy_qual  = ""
        self.nocopy_name  = ""
        self.nocopy_by    = CopyDeletedBy::Declared
        self.nocopy_at    = SourceRange::invalid()
        self.nocopy_self  = false
        self.nocopy_said  = ""
        self.hidden_qual  = ""
        self.hidden_at    = SourceRange::invalid()
        self.unready_name = ""
        self.unready_at   = SourceRange::invalid()
        self.unready_by   = ""
    }

    /// The group names a Kairo record that copies only from a non-const
    /// lvalue, and is about copying one.
    fn explained(self) -> bool {
        return self.about_copy && !self.why_rec.is_empty() && self.why_ctor_at.is_valid()
    }

    /// The group is clang failing to copy a Kairo record that has no copy
    /// from a const object: the record its text names is the one found.
    fn cannot_copy(self) -> bool {
        if self.nocopy_qual.is_empty() || self.nocopy_said.is_empty() {
            return false
        }

        return clang_names_record(self.nocopy_said, self.nocopy_qual)
    }
}

/// One instance per bridged clang CompilerInstance (i.e. per TU).
/// Thread-confined: writes only to this TU's BufferedDiagSink, preserving
/// the byte-identical serial/parallel guarantee.
pub class ClangDiagAdapter derives clang::DiagnosticConsumer {
    pub var sink: *BufferedDiagSink = unset_ptr<BufferedDiagSink>()
    pub var ksm:  *SourceManager    = unset_ptr<SourceManager>() ///< Kairo SM, for span construction
    pub var kfid: FileID ///< Kairo fid of the TU being compiled

    /// The live fid map. Asked per diagnostic, never snapshotted.
    ///
    /// Not cached as a clang::FileID: FrontendAction::BeginSourceFile calls
    /// clearIDTables and clang restarts its ID counter after that, so a
    /// stored id would match whatever header happens to land on the same ID,
    /// and every diagnostic in that header would render against this TU's
    /// Kairo file at a bogus offset. The map knows when it was last rebound.
    pub var locmap: unsafe *ClangLocMap

    /// A header set's own clang instance maps its files through ITS table,
    /// not the backend's locmap: clang FileID hash -> Kairo fid, 0 for none
    /// (HeaderSet::cfid_to_kfid). Set instead of `locmap` for that instance;
    /// a raw table rather than the set so this layer never imports Interop's
    /// HeaderSet (which imports the backend, which imports this).
    pub var fidmap: unsafe *const llvm::DenseMap<u64, u32> = &null ///< HeaderSet::cfid_to_kfid (u64 key: see there).
    /// A header set's synthesized main buffer: line - 1 -> the .k import
    /// span that line includes (HeaderSet::_main_locs). Null otherwise.
    pub var  main_locs: unsafe *const [SourceRange]      = &null
    priv var _lo:       unsafe *const clang::LangOptions = &null ///< owned by the CI, valid for the action.

    /// A header set's first parse: where each error is, as clang names the
    /// place, for the set to tell which of its headers a failed parse blames
    /// (HeaderSet::blamed). The file's FileEntry name, or for an error in
    /// the set's main buffer (a header not found) the line. Null otherwise.
    pub var err_files: unsafe *[string] = &null
    pub var err_lines: unsafe *[usize]  = &null

    /// Note-attachment state: clang emits notes as separate HandleDiagnostic
    /// calls (lvl == Note) immediately after their primary, which stays
    /// open in _g until the next primary or flush.
    priv var _last_fwded: bool = false
    /// the diagnostic before was dropped, and its notes go with it
    priv var _dropped: bool = false
    /// The open primary is clang's "redefinition of 'X'" in a C++ file:
    /// the file it is in, and X (see _explain_redefinition). Empty otherwise.
    priv var _redef_file: string = ""
    priv var _redef_name: string = ""

    /// The codegen compile of a Kairo TU (CodegenJob): an error inside C++
    /// that a template instantiation from Kairo code reached is reported at
    /// that Kairo code (_flush_group). Off for a header set's own parse and
    /// fills and for a C/C++ input, whose chains end in C++ or at an import.
    pub var reanchor: bool = false
    /// Show the re-anchored error's C++ instantiation chain (--diag-cxx-chain).
    pub var cxx_chain: bool = false
    /// Directories whose files are the library's (ResourceLayout::library_dirs):
    /// a frame in a `.k` there is never the anchor, the user's call into it is
    pub var lib_roots: [string]

    /// The group being collected: clang's primary and the notes after it,
    /// built into one Diagnostic when the next primary arrives or at
    /// flush. The anchor of a re-anchored error is in a note (the outermost
    /// instantiation frame), so nothing is built before the group is whole;
    /// what needs the clang::Diagnostic (ranges, fix-its, the record a
    /// copy fails for) is read in HandleDiagnostic, the only place it lives.
    priv var _g: ClangDiagGroup
    /// A re-anchored error not yet emitted: the next group re-anchored at
    /// the same Kairo place is folded into it, so one call gets one error.
    priv var _held:    *DiagBuilder? = null                   ///< owned; emitted by _emit_held
    priv var _held_at: SourceRange   = SourceRange::invalid()

    /// # clang::DiagnosticConsumer overrides

    pub override fn BeginSourceFile(self,
                                    const lo: clang::LangOptions,
                                    pp:       unsafe *const clang::Preprocessor) {
        self._lo = unsafe &lo
    }

    pub override fn EndSourceFile(self) {
        self._flush_all()
        self._lo = &null
    }

    override fn HandleDiagnostic(self,
                                 lvl:        clang::DiagnosticsEngine::Level,
                                 const info: clang::Diagnostic) {
        // MANDATORY first: base impl maintains NumErrors/NumWarnings, which
        // CompilerInstance::ExecuteAction reads for pass/fail.
        clang::DiagnosticConsumer::HandleDiagnostic(self, lvl, info)
        if self.err_files != &null
            && (lvl == clang::DiagnosticsEngine::Error || lvl == clang::DiagnosticsEngine::Fatal) {
            self._note_error_site(info)
        }

        var msg     = self._format(info)
        var kloc    = self._to_kairo_loc(info)              // invalid == "none"
        var is_note = lvl == clang::DiagnosticsEngine::Note

        // A loc in no file Kairo loaded still names one clang knows. Keep it
        // in the text, as the TextDiagnosticPrinter this replaces did, so a
        // header-set diagnostic before its fids exist (build time) is not
        // left pointing nowhere.
        if !kloc.is_valid() && info.hasSourceManager() && info.getLocation().isValid() {
            var pl = info.getSourceManager().getPresumedLoc(info.getLocation())
            if pl.isValid() {
                var file = string(
                    unsafe ((llvm::StringRef(pl.getFilename()).str().c_str() as unsafe *const u8) as *const u8),
                )

                msg = f"{file}:{pl.getLine()}:{pl.getColumn()}: {msg}"
            }
        }

        if is_note && self._dropped {
            return
        }

        self._dropped = false

        // "'hn_test' declared here" about a module namespace: codegen wrote it,
        // so the note points at an arbitrary token of the user's `.k` file and
        // names nothing they declared. A namespace from a header keeps
        // its note.
        if is_note
            && kloc.is_valid()
            && self._in_kairo_source(kloc)
            && (clang_diag_names_namespace(info) || self._declared_elsewhere(kloc, msg)) {
            return
        }

        if is_note && self._last_fwded && self._g.on {
            // "from 'diagnose_if' attribute on 'operator()'": how codegen
            // carried the diagnostic, at the place it is already reported at
            if self._g.ours && msg.starts_with("from 'diagnose_if' attribute") {
                return
            }

            var frame = ClangDiagAdapter::_is_frame(msg)
            self._add_note(kloc, msg, frame)
            self._note_cause(info, msg)
            if frame {
                self._note_callee(info)
            }

            self._explain_redefinition(kloc, info)
            return
        }

        self._flush_open()
        if lvl == clang::DiagnosticsEngine::Warning
            && kloc.is_valid()
            && self._in_kairo_source(kloc)
            && info.getID() == (clang::diag::ext_offsetof_non_standardlayout_type as u32) {
            // The program's own `offsetof` names its type through `typeof`
            // (EmitIR::_offsetof). Any other in Kairo source is codegen's,
            // where a record keeps its zero-sized fields, and says nothing
            // about the program.
            var ty  = find(msg, "'typeof(", 0)
            var aka = " (aka "
            var ak  = find(msg, aka, 0)
            if ty == usize::MAX {
                self._dropped = true
                return
            }

            if ak != usize::MAX {
                var from = ak + aka.size()
                msg = msg[0..ty].copy() + msg[from..msg.size() - 1].copy()
            }
        }

        // -Wall is about the C++ of the build, as it is where a C++ file includes
        // a .k (KairoFileWarnings). And Kairo source follows no C++ standard: a
        // construct newer than the one the C++ is compiled as is codegen's or
        // the builtin library's spelling. A C++ header the file imports keeps
        // both
        if lvl == clang::DiagnosticsEngine::Warning
            && kloc.is_valid()
            && self._in_kairo_source(kloc) {
            var group = ClangDiagAdapter::_warning_group(info)
            if (group.starts_with("c++") && group.ends_with("-extensions"))
                || clang_diag_not_asked(info) {
                self._dropped = true
                return
            }
        }

        // A header of the library is not the build's C++ either. What clang
        // shows by default stays: a deprecated destructor of the program's own
        // class is reported where a template of the runtime runs it
        if lvl == clang::DiagnosticsEngine::Warning
            && kloc.is_valid()
            && !self._in_kairo_source(kloc)
            && clang_diag_off_by_default(info)
            && self._in_library(kloc) {
            self._dropped = true
            return
        }

        // `ffi "c"` returning a struct is C's own signature (C890W).
        if lvl == clang::DiagnosticsEngine::Warning
            && kloc.is_valid()
            && self._in_kairo_source(kloc)
            && clang_diag_returns_c_record(
                info,
                LowerTargets::c_floats(),
                LowerTargets::c_bytes(),
            ) {
            self._dropped = true
            return
        }

        self._redef_file = ""
        self._redef_name = ""
        if lvl == clang::DiagnosticsEngine::Error
            && kloc.is_valid()
            && (!self._in_kairo_source(kloc))
            && msg.starts_with("redefinition of \x27") {
            // "redefinition of 'Base'" (or "... as different kind of
            // symbol"): the quoted name, quotes kept.
            var q2: usize = 17
            while q2 < msg.size() && msg.data()[q2] != ('\x27' as u8) {
                q2 += 1
            }

            if q2 < msg.size() {
                self._redef_file = self.ksm->get_filename(kloc)
                self._redef_name = msg[16..q2 + 1].copy()
            }
        }

        var code = self._map_code(lvl, info) // C0xxx{E,W,R} / CL001x
        var own  = take_instance_diag(&msg)
        if own != DiagID::Invalid {
            code = DiagCode(own)
        } else if lvl == clang::DiagnosticsEngine::Warning
            && kloc.is_valid()
            && self._in_kairo_source(kloc)
            && !self._user_kairo(kloc) {
            // the library's own text, or a helper codegen wrote
            self._dropped = true
            return
        }

        // A float literal out of its type's range in Kairo source names the
        // type Kairo wrote it at, never the C++ spelling it was handed over as.
        if kloc.is_valid() && self._in_kairo_source(kloc) && self._is_float_literal_range(info) {
            msg = ClangDiagAdapter::_kairo_type_names(msg)
        }

        // An access error in Kairo's own emitted C++ is never the user's:
        // AccessCheck admitted the access, and the record's C++ access
        // levels and friend list (InterfaceEmitter::_cxx_vis, _friends) are
        // meant to admit exactly that. Said as the compiler bug it is, not
        // as a clang error the user should fix. A C++ host's own access
        // errors (kcc) are in its own file and stay clang's.
        if lvl == clang::DiagnosticsEngine::Error
            && kloc.is_valid()
            && self._in_kairo_source(kloc)
            && self._is_access_error(info) {
            code = DiagCode(DiagID::I003E)
            msg = "code generation refuses an access Kairo accepted (the access check and the compiled record's access levels or friends disagree; a compiler bug): " + msg
        }

        // A header rewritten between its precompiled form being built and a
        // codegen unit loading it: clang's text names the file and the
        // precompiled header, which is a path nobody wrote. Said as
        // HeaderIndex says it when it sees the edit first.
        if lvl == clang::DiagnosticsEngine::Fatal
            && info.getID() == (clang::diag::err_fe_ast_file_modified as u32) {
            code = DiagCode(DiagID::I102F)
            msg += "; a header changed on disk while it was being compiled, compile again once it stops changing"
        }

        var unsafe *de = info.getDiags()
        var stays = lvl == clang::DiagnosticsEngine::Warning
            && de != &null
            && de->getWarningsAsErrors()
        if kloc.is_valid() {
            self._g.reset()
            self._g.on    = true
            self._g.ours  = own != DiagID::Invalid
            self._g.stays = stays
            self._g.code  = code
            self._g.at    = kloc
            self._g.msg   = msg.copy()
            self._collect_ranges_and_fixits(info)
            self._note_cause(info, msg)
            // stays open for trailing notes; built in _flush_open
        } else {
            // loc-less (cc1 args, target setup, header-blamed): plain no-loc
            self._emit_held()
            var b = self.sink->report(code, msg.copy())
            if stays {
                b.stay_warning()
            }

            b.emit()
        }

        self._last_fwded = true
    }

    // Not an override: DiagnosticConsumer::finish is gone from clang 23. Every
    // owner calls it before it drops the adapter, and the destructor flushes
    // what is left.
    pub fn finish(self) {
        self._flush_all()
    }

    // IncludeInDiagnosticCounts: leave defaulted (true).

    fn ClangDiagAdapter(self) = default

    // Not transferable: clang holds it as its consumer and it owns the held DiagBuilder; a copy would flush it twice.
    @copy fn ClangDiagAdapter(self, const other: Self) = delete

    fn op finally (self) {
        self._flush_all()
    }

    /// # internals

    /// Records where `info` is for `err_files` / `err_lines`: by clang's own
    /// names, since the header has no Kairo fid before its set is indexed. An
    /// error in a macro expansion counts for the file the macro is used in.
    priv fn _note_error_site(self, const info: clang::Diagnostic) {
        if !info.hasSourceManager() || info.getLocation().isInvalid() {
            return
        }

        var *csm = &info.getSourceManager()
        var dec  = csm->getDecomposedExpansionLoc(info.getLocation())
        if dec.first == csm->getMainFileID() {
            if self.err_lines != &null {
                self.err_lines->push(
                    csm->getLineNumber(dec.first, dec.second) as usize,
                )
            }

            return
        }

        var fe = csm->getFileEntryRefForID(dec.first)
        if !fe.has_value() { // a scratch buffer, <built-in>: no file to blame.
            return
        }

        var name = fe->getName()
        self.err_files->push(
            string(
                unsafe ((name.data() as unsafe *const u8) as *const u8),
                name.size(),
            ),
        )
    }

    /// The Kairo fid behind a clang FileID, or u32(-1) for none: through the
    /// header set's table when one is set, else the backend's locmap.
    priv fn _kfid_of(self, cfid: clang::FileID, const csm: clang::SourceManager) -> FileID {
        if self.fidmap != &null {
            var it = self.fidmap->find(cfid.getHashValue() as u64)
            if it != self.fidmap->end() && it->second != 0 {
                return it->second
            }

            // The table fills at index(), after the build. A build-time
            // diagnostic (a bad header) would otherwise render as bare
            // text with no snippet: load the header by path instead.
            // load_file is _load_mu-guarded, so the pool thread may call it.
            return self._load_by_path(cfid, csm)
        }

        // Neither: a C/C++ input compiled by clang's own driver (ClangJobs).
        // Kairo never loaded its files, so load them as they are named.
        if self.locmap == &null {
            return self._load_by_path(cfid, csm)
        }

        return self.locmap->kairo_fid(cfid)
    }

    priv fn _load_by_path(self, cfid: clang::FileID, const csm: clang::SourceManager) -> FileID {
        var none = (u32::MAX as FileID)
        if is_null_addr(self.ksm) {
            return none
        }

        var fe = csm.getFileEntryRefForID(cfid)
        if !fe.has_value() {
            return none
        }

        var name = fe->getName()
        var p = Path(
            string(
                unsafe ((name.data() as unsafe *const u8) as *const u8),
                name.size(),
            ),
        )

        // Checked here: load_file reports a missing path as I005F itself.
        if !p.exists() || !p.is_regular_file() {
            return none
        }

        // Indexed here: this runs on a pool worker (a header set's parse),
        // so the build is done on this thread rather than queued.
        // clang's offset is a Kairo offset only for the bytes clang lexed
        // (ClangLocMap::lexed_size, no disk read): a file
        // rewritten since then gets no fid and the diagnostic goes out
        // loc-less; HeaderIndex reports the rewrite if the set gets there.
        var kf = self.ksm->fid_of_size(
            p,
            ClangLocMap::lexed_size(csm, cfid),
            true,
            true,
        ).fid
        // load_file builds the line index on the pool; a diagnostic rendered
        // before it is done reads line 0, column 0.
        if kf != none {
            self.ksm->wait_for_line_index(kf)
        }

        return kf
    }

    priv fn _format(self, const info: clang::Diagnostic) -> string {
        var s: llvm::SmallString<256>
        info.FormatDiagnostic(&s)
        var msg = ClangDiagAdapter::_member_wrapper_names(
            ClangDiagAdapter::_array_record_names(
                string(
                    unsafe ((s.str().str().c_str() as unsafe *const u8) as *const u8),
                ),
            ),
        )

        // Kairo's `sizeof T`, `alignof T` and a whole-held member read as
        // the source wrote them
        msg = ClangDiagAdapter::_unwrap_names(
            msg,
            LowerTargets::zst_member_whole(),
            "",
            "",
        )

        msg = ClangDiagAdapter::_unwrap_names(
            msg,
            LowerTargets::kairo_sizeof(),
            "sizeof(",
            ")",
        )

        return ClangDiagAdapter::_unwrap_names(
            msg,
            LowerTargets::kairo_alignof(),
            "alignof(",
            ")",
        )
    }

    /// `msg` with every `name<A>` (a leading `::` included) written
    /// `open A close`.
    priv static fn _unwrap_names(const msg:   string,
                                 const name:  string,
                                 const open:  string,
                                 const close: string) -> string {
        var key       = name.copy() + "<"
        var out       = ""
        var i:  usize = 0
        while i < msg.size() {
            var at = i
            if msg.size() - i > 2
                && msg.data()[i] == (':' as u8)
                && msg.data()[i + 1] == (':' as u8) {
                at = i + 2
            }

            if !has_at(msg, at, key) {
                var e = utf8_next(msg, i)
                out.push_string(msg[i..e])
                i = e
                continue
            }

            var j:     usize = at + key.size()
            var from         = j
            var depth: usize = 0
            while j < msg.size() {
                var ch = msg.data()[j]
                if ch == ('<' as u8) || ch == ('(' as u8) || ch == ('[' as u8) {
                    depth += 1
                } else if ch == ('>' as u8) && depth == 0 {
                    break
                } else if (ch == ('>' as u8) || ch == (')' as u8) || ch == (']' as u8))
                    && depth > 0 {
                    depth -= 1
                }

                j += 1
            }

            if j >= msg.size() {
                var e = utf8_next(msg, i)
                out.push_string(msg[i..e])
                i = e
                continue
            }

            out.push_string(open)
            out.push_string(msg[from..j])
            out.push_string(close)
            i = j + 1
        }

        return out
    }

    /// `msg` with every zero-sized member alias (`::__kairo_m<T, I, O>`, the
    /// backend form of a field a generic argument decides) named as the type
    /// it stands for: what clang's `(aka ...)` names, else `T`.
    priv static fn _member_wrapper_names(const msg: string) -> string {
        var key       = LowerTargets::zst_member() + "<"
        var out       = ""
        var i:  usize = 0
        while i < msg.size() {
            var at = i
            if msg.size() - i > 2
                && msg.data()[i] == (':' as u8)
                && msg.data()[i + 1] == (':' as u8) {
                at = i + 2
            }

            if !has_at(msg, at, key) {
                var e = utf8_next(msg, i)
                out.push_string(msg[i..e])
                i = e
                continue
            }

            // the first argument, up to the top-level comma, and the `>`
            // that closes the list
            var j:     usize = at + key.size()
            var from         = j
            var first        = usize::MAX
            var depth: usize = 0
            while j < msg.size() {
                var ch = msg.data()[j]
                if ch == ('<' as u8) || ch == ('(' as u8) {
                    depth += 1
                } else if (ch == ('>' as u8) || ch == (')' as u8)) && depth > 0 {
                    depth -= 1
                } else if ch == ('>' as u8) {
                    break
                } else if ch == (',' as u8) && depth == 0 && first == usize::MAX {
                    first = j
                }

                j += 1
            }

            if j >= msg.size() {
                var e = utf8_next(msg, i)
                out.push_string(msg[i..e])
                i = e
                continue
            }

            if first == usize::MAX {
                first = j
            }

            j += 1
            // clang quotes both: `'::__kairo_m<T, I, O>' (aka 'Y')` reads 'Y'
            var aka = "' (aka '"
            if has_at(msg, j, aka) {
                var q     = msg.data()[j]
                var named = j + aka.size()
                var k     = named
                while k < msg.size() && msg.data()[k] != q {
                    k += 1
                }

                if k + 1 < msg.size() && msg.data()[k + 1] == (')' as u8) {
                    out.push_string(msg[named..k])
                    out.push(q)
                    i = k + 2
                    continue
                }
            }

            out.push_string(msg[from..first])
            i = j
        }

        return out
    }

    /// `msg` with every array record (`::__kairo_arr<E, N>`, the backend
    /// form of a fixed array as a template argument or pointee) named as the
    /// array it holds, `E[N]`, nested records as one array (`int[3][2]`): the
    /// record is backend spelling, the array is what the source wrote.
    priv static fn _array_record_names(const msg: string) -> string {
        var key       = LowerTargets::array_record() + "<"
        var out       = ""
        var i:  usize = 0
        while i < msg.size() {
            var at = i
            if msg.size() - i > 2
                && msg.data()[i] == (':' as u8)
                && msg.data()[i + 1] == (':' as u8) {
                at = i + 2
            }

            if !has_at(msg, at, key) {
                var e = utf8_next(msg, i)
                out.push_string(msg[i..e])
                i = e
                continue
            }

            // the record's arguments: the element up to the last top-level
            // comma, then the extent
            var j     = at + key.size()
            var k     = j
            var depth = 1
            var comma = usize::MAX
            while k < msg.size() {
                var c = msg.data()[k]
                if c == ('<' as u8) {
                    depth += 1
                } else if c == ('>' as u8) {
                    depth -= 1
                    if depth == 0 {
                        break
                    }
                } else if c == (',' as u8) && depth == 1 {
                    comma = k
                }

                k += 1
            }

            if k == msg.size() || comma == usize::MAX {
                var e = utf8_next(msg, i)
                out.push_string(msg[i..e])
                i = e
                continue
            }

            var elem = ClangDiagAdapter::_array_record_names(
                msg[j..comma].copy(),
            )

            var e0 = comma + 1
            while e0 < k && msg.data()[e0] == (' ' as u8) {
                e0 += 1
            }

            var dim = "[" + msg[e0..k].copy() + "]"
            var br  = find(elem, "[", 0)
            if br == usize::MAX {
                out.push_string(elem)
                out.push_string(dim)
            } else {
                out.push_string(elem[0..br].copy())
                out.push_string(dim)
                out.push_string(elem[br..elem.size()].copy())
            }

            i = k + 1
        }

        return out
    }

    /// clang loc -> Kairo SourceRange via EXPANSION loc (never spelling loc:
    /// arena literals spell in <kairo-literals>; expansion is the .kro span).
    /// The FileID names the Kairo fid (ClangLocMap::kairo_fid): this TU's,
    /// another Kairo file's in the block, or an imported C++ header's by
    /// path. Offsets in any of them ARE byte offsets in that Kairo file (same
    /// bytes), so the mapping is direct construction against THAT fid.
    ///
    /// Returns SourceRange::invalid() for "none": a loc in no file Kairo
    /// loaded (runtime include, scratch buffer) -> loc-less forward; policy
    /// layer classifies.
    priv fn _to_kairo_loc(self, const info: clang::Diagnostic) -> SourceRange {
        if !info.hasSourceManager() || info.getLocation().isInvalid() {
            return SourceRange::invalid()
        }

        var dec = info.getSourceManager().getDecomposedExpansionLoc(
            info.getLocation(),
        )

        var *csm = &info.getSourceManager()
        // The set's own `#include` lines: the .k import that wrote them.
        if self.main_locs != &null && dec.first == csm->getMainFileID() {
            var line = (csm->getLineNumber(dec.first, dec.second) as usize)
            if line > 0 && line <= self.main_locs->size() {
                return (*self.main_locs)[line - 1]
            }

            return SourceRange::invalid()
        }

        var kf = self._kfid_of(dec.first, *csm)
        if kf == (u32::MAX as FileID) {
            return SourceRange::invalid()
        }

        // dec.second == byte offset in kf. Single-byte primary span;
        // ranges/fixits widen it in _apply_ranges_and_fixits.
        return self._range_in_file(kf, dec.second as usize, 1)
    }

    /// `len` bytes of `kf` from `off`, cut at the end of the file: a length
    /// read off a C++ name or token says nothing about the Kairo bytes at the
    /// place it is anchored on.
    priv fn _range_in_file(self, kf: FileID, off: usize, len: usize) -> SourceRange {
        var size = self.ksm->get_file_size(kf)
        if off > size {
            return SourceRange::invalid()
        }

        return self.ksm->get_range(
            kf,
            off,
            if (len > size - off) => (size - off) else => len,
        )
    }

    /// Translates one clang CharSourceRange into a Kairo SourceRange in the
    /// fid its BEGIN is in, or invalid if the end is in a different file (or
    /// in none): a span cannot cross files.
    priv fn _range_in_kfid(self,
                           const cr:   clang::CharSourceRange,
                           const info: clang::Diagnostic) -> SourceRange {
        if !cr.isValid() || !info.hasSourceManager() {
            return SourceRange::invalid()
        }

        var b = info.getSourceManager().getDecomposedExpansionLoc(cr.getBegin())
        var e = info.getSourceManager().getDecomposedExpansionLoc(cr.getEnd())

        // A range in a set's injected main has no Kairo bytes behind it.
        if self.main_locs != &null && b.first == info.getSourceManager().getMainFileID() {
            return SourceRange::invalid()
        }

        var kb = self._kfid_of(b.first, info.getSourceManager())
        if kb == (u32::MAX as FileID) {
            return SourceRange::invalid()
        }

        if self._kfid_of(e.first, info.getSourceManager()) != kb {
            return SourceRange::invalid()
        }

        var start: usize = (b.second as usize)
        var end:   usize = (e.second as usize)

        // Token ranges end at the START of the last token. Without dragging
        // clang::Lexer::MeasureTokenLength (needs stashed LangOptions) into
        // the adapter, cover at least the first byte of that token.
        // TODO(diag): exact token end via MeasureTokenLength once LangOptions
        // is stashed in BeginSourceFile.
        if cr.isTokenRange() {
            var tlen: u32 = 1
            if self._lo != &null {
                tlen = clang::Lexer::MeasureTokenLength(
                    cr.getEnd(),
                    info.getSourceManager(),
                    *self._lo,
                )

                if tlen == 0 {
                    tlen = 1
                }
            }

            end += (tlen as usize)
        }

        if end <= start {
            end = start + 1
        }

        return self._range_in_file(kb, start, end - start)
    }

    /// `msg` is a "'X' declared here" note whose location in a `.k` file
    /// does not spell X: the declaration is one codegen wrote (a module
    /// namespace, under typo correction, passes its name as text, so
    /// clang_diag_names_namespace cannot see it), and the note would point
    /// the user at an unrelated token.
    priv fn _declared_elsewhere(self, kloc: SourceRange, const msg: string) -> bool {
        if !msg.ends_with("declared here") {
            return false
        }

        var q1: usize = msg.size()
        var q2: usize = msg.size()
        for var i: usize = 0; i < msg.size(); ++i {
            if msg.data()[i] != ('\'' as u8) {
                continue
            }

            if q1 == msg.size() {
                q1 = i
            } else {
                q2 = i
                break
            }
        }

        if q2 == msg.size() || q2 <= q1 + 1 {
            return false
        }

        var name = msg[q1 + 1..q2].copy()
        // A qualified name is spelled by its last component at the declaration.
        for var i: usize = name.size(); i > 1; --i {
            if name.data()[i - 1] == (':' as u8) && name.data()[i - 2] == (':' as u8) {
                name = name[i..].copy()
                break
            }
        }

        if name.size() == 0 {
            return false
        }

        var line = self.ksm->get_full_line(kloc.start)
        var col  = self.ksm->get_line_col(kloc.start).column
        if col == 0 || col - 1 >= line.size() {
            return false
        }

        var rest = line[col - 1..].copy()
        return !rest.starts_with(name)
    }

    /// `r` is in a `.k` file: C++ Kairo emitted, not a host's own source.
    priv fn _in_kairo_source(self, r: SourceRange) -> bool {
        var nm = self.ksm->get_filename(r)
        var n  = nm.size()
        return n >= 2 && nm.data()[n - 2] == ('.' as u8) && nm.data()[n - 1] == ('k' as u8)
    }

    /// clang's access refusals of a member, a constructor or a destructor:
    /// the IDs whose text says "is a private member", "calling a private
    /// constructor" or "has private destructor" (and their protected
    /// forms). `calling a private destructor` (err_access_dtor) and the
    /// special-member forms `has private copy constructor`
    /// (err_access_base_ctor, err_access_field_ctor) are not among them.
    priv fn _is_access_error(self, const info: clang::Diagnostic) -> bool {
        var id = info.getID()
        return id == (clang::diag::err_access as u32)
            || id == (clang::diag::err_access_ctor as u32)
            || id == (clang::diag::err_access_friend_function as u32)
            || id == (clang::diag::err_access_dtor_base as u32)
            || id == (clang::diag::err_access_dtor_vbase as u32)
            || id == (clang::diag::err_access_dtor_temp as u32)
            || id == (clang::diag::err_access_dtor_exception as u32)
            || id == (clang::diag::err_access_dtor_field as u32)
            || id == (clang::diag::err_access_dtor_var as u32)
            || id == (clang::diag::err_access_dtor_ivar as u32)
    }

    /// clang's "magnitude of floating-point constant too large / too small
    /// for type '<T>'" (-Wliteral-range).
    priv fn _is_float_literal_range(self, const info: clang::Diagnostic) -> bool {
        var id = info.getID()
        return id == (clang::diag::warn_float_overflow as u32)
            || id == (clang::diag::warn_float_underflow as u32)
    }

    /// `msg` with every quoted C++ builtin type spelling (`'_Float16'`,
    /// `'double'`) replaced by the Kairo type it spells (`'f16'`, `'f64'`).
    /// Only for text about Kairo source, where each such spelling is the one
    /// codegen wrote for that builtin (builtin_for_cxx).
    priv static fn _kairo_type_names(const msg: string) -> string {
        var out       = ""
        var i:  usize = 0
        while i < msg.size() {
            var e = utf8_next(msg, i)
            var c = msg.data()[i]
            out.push_string(msg[i..e])
            i = e
            if c != ('\x27' as u8) {
                continue
            }

            var j = i
            while j < msg.size() && msg.data()[j] != ('\x27' as u8) {
                j += 1
            }

            if j == msg.size() {
                continue
            }

            var name = msg[i..j].copy()
            var k    = builtin_for_cxx(name, "", "")
            if k == BuiltinKind::COUNT {
                out.push_string(name)
            } else {
                out.push_string(builtin_info(k)->spelling)
            }

            out.push('\x27' as u8)
            i = j + 1
        }

        return out
    }

    priv fn _has(self, const s: string, const sub: string) -> bool {
        return find(s, sub, 0) != usize::MAX
    }

    priv fn _map_severity(self, lvl: clang::DiagnosticsEngine::Level) -> DiagSeverity {
        // Stage 1: backend-detected user error. Fatal maps to Error here;
        // Stage 2 flips E->F ("compiler bug") via CompilerInvocation policy,
        // in ONE place: here.
        if lvl == clang::DiagnosticsEngine::Fatal {
            return DiagSeverity::Error
        }

        if lvl == clang::DiagnosticsEngine::Error {
            return DiagSeverity::Error
        }

        if lvl == clang::DiagnosticsEngine::Warning {
            return DiagSeverity::Warning
        }

        if lvl == clang::DiagnosticsEngine::Remark {
            return DiagSeverity::Remark
        }

        if lvl == clang::DiagnosticsEngine::Note {
            return DiagSeverity::Note
        }

        return DiagSeverity::Ignored
    }

    /// Grouped diags (have a -W option) map into the stable C-code space
    /// (Clang.diag.toml, keyed via clang_diag_number). Ungrouped diags
    /// (hard errors, unattached notes) fall back to the CL001 placeholder
    /// family, which carries every severity letter.
    priv fn _map_code(self,
                      lvl:        clang::DiagnosticsEngine::Level,
                      const info: clang::Diagnostic) -> DiagCode {
        var sev = self._map_severity(lvl)
        var num = clang_diag_number(ClangDiagAdapter::_warning_group(info))
        if num != 0 {
            return DiagCode(Diag::C(num, sev))
        }

        return DiagCode(Diag::CL(1, sev))
    }

    /// The -W group of a diagnostic, without the -W; empty when it has none
    priv static fn _warning_group(const info: clang::Diagnostic) -> string {
        var unsafe *de = info.getDiags()
        if de == &null {
            return ""
        }

        var wopt = de->getDiagnosticIDs()->getWarningOptionForDiag(info.getID())

        if wopt.empty() {
            return ""
        }

        return string(
            unsafe ((wopt.str().c_str() as unsafe *const u8) as *const u8),
        )
    }

    /// The primary's highlighted ranges and its fix-its, into _g.
    priv fn _collect_ranges_and_fixits(self, const info: clang::Diagnostic) {
        if !info.hasSourceManager() {
            return
        }

        var nr = info.getNumRanges()
        for var i: u32 = 0; i < nr; ++i {
            var r = self._range_in_kfid(info.getRange(i), info)
            if r.is_valid() {
                self._g.hl.push(r)
            }
        }

        // A clang fix-it is an edit to the EMITTED C++, and most emitted
        // tokens have no Kairo token of their own: `const`, `&`, a cast, a
        // qualifier all carry the location of whatever Kairo token they were
        // generated from. Applied to the Kairo source such an edit is
        // nonsense: `const &` inserted into the middle of `other`. So a
        // hint survives only where the C++ edit IS a Kairo edit: it removes
        // or replaces exactly one token that the emitted C++ spells the same
        // as the Kairo source does. Never an insertion: an insertion point
        // between emitted tokens names no Kairo position. All-or-nothing
        // over the diagnostic's hints, because clang's multi-hint fixes are
        // one edit and half of one is worse than none. The message stays.
        var nf = info.getNumFixItHints()
        if nf == 0 {
            return
        }

        for var i: u32 = 0; i < nf; ++i {
            if !self._kairo_fixit(info.getFixItHint(i), info) {
                return
            }
        }

        for var i: u32 = 0; i < nf; ++i {
            var h  = info.getFixItHint(i)
            var rr = self._range_in_kfid(h.RemoveRange, info)
            var text = string(
                unsafe ((h.CodeToInsert.data() as unsafe *const u8) as *const u8),
                h.CodeToInsert.size(),
            )

            // No text: the edit is a removal (_replay).
            var fx = ClangFixEdit()
            fx.at   = rr
            fx.text = text.copy()
            self._g.fixes.push(fx)
        }
    }

    /// `h` is a removal or a replacement of ONE token whose spelling in the
    /// emitted C++ equals the Kairo text at the position it maps to. The C++
    /// spelling is read at the SPELLING location: a token the emitter
    /// synthesized is spelled in a scratch buffer and only EXPANDS into the
    /// Kairo file, so its text there differs from the Kairo token it borrowed
    /// a location from, and that difference is exactly what rejects it.
    priv fn _kairo_fixit(self, const h: clang::FixItHint, const info: clang::Diagnostic) -> bool {
        if h.InsertFromRange.isValid() {
            return false
        }

        if self._lo == &null { // no LangOptions: no token measure, no proof.
            return false
        }

        var cr = h.RemoveRange
        if !cr.isValid() || !cr.isTokenRange() {
            return false
        }

        if cr.getBegin() != cr.getEnd() { // a token range of exactly one token.
            return false
        }

        var rr = self._range_in_kfid(cr, info)
        if !rr.is_valid() || rr.is_empty() {
            return false
        }

        var *sm = &info.getSourceManager()
        var sp  = sm->getSpellingLoc(cr.getBegin())
        var len = clang::Lexer::MeasureTokenLength(sp, *sm, *self._lo)
        if len == 0 {
            return false
        }

        var        bad   = false
        var unsafe *data = sm->getCharacterData(sp, unsafe &bad)
        if bad || data == &null {
            return false
        }

        var cxx_v = string(
            unsafe ((data as unsafe *const u8) as *const u8),
            len as usize,
        )

        return cxx_v == self.ksm->get_text(rr)
    }

    /// After clang's "previous definition is here" for an open
    /// "redefinition of 'X'" whose two definitions are in two different C++
    /// files: say why that is an error in Kairo at all. Every C++
    /// header a Kairo file imports is parsed into ONE translation unit
    /// (HeaderSet), so two headers that each define `struct Base` are C++'s
    /// redefinition, though neither header includes the other and C++ users
    /// would never see them together. Moving the two imports into different
    /// Kairo files does not help: one program sees one definition of each
    /// C/C++ entity, so that is still an error (R073E when the definitions
    /// differ, an R001E at type check when they agree).
    /// Without this the user saw only
    /// clang's error and, under it, every name of both headers unresolved.
    priv fn _explain_redefinition(self, kloc: SourceRange, const info: clang::Diagnostic) {
        if self._redef_file.is_empty() || (!kloc.is_valid()) || self._in_kairo_source(kloc) {
            return
        }

        if info.getID() != (clang::diag::note_previous_definition as u32) {
            return
        }

        var prev = self.ksm->get_filename(kloc)
        if prev == self._redef_file {
            return
        }

        var note = ClangDiagAdapter::two_headers_define(
            prev,
            self._redef_file,
            self._redef_name,
        )

        self._redef_file = ""
        self._redef_name = ""
        self._attach_child_note(SourceRange::invalid(), note)
    }

    /// Why two C/C++ headers, `prev` and `file`, may not both define `name`
    /// (quotes included), and the ways out. One text for clang's
    /// redefinition in one header set and DeclImport's R001E across sets.
    /// The files are named by file name, by path only when those are equal.
    pub static fn two_headers_define(const prev: string,
                                     const file: string,
                                     const name: string) -> string {
        var a = Path::filename_of(prev)
        var b = Path::filename_of(file)
        if a == b {
            a = prev.copy()
            b = file.copy()
        }

        return f"'{a}' and '{b}' both define {name}: every C++ header a Kairo file imports is parsed into one translation unit, and one program sees one definition of each C/C++ entity, so two headers cannot both define the same name, whichever Kairo files import them; import only one of them, put one of the definitions in a namespace, or give it a different name"
    }

    priv fn _attach_child_note(self, kloc: SourceRange, msg: string) {
        self._add_note(kloc, msg, false)
    }

    priv fn _add_note(self, kloc: SourceRange, const msg: string, frame: bool) {
        if !self._g.on {
            return
        }

        var n = ClangNote()
        n.at    = kloc
        n.msg   = msg.copy()
        n.frame = frame
        self._g.notes.push(n)
    }

    /// The open group is whole: build it. A held re-anchored error stays
    /// held, since the next group may fold into it (_flush_all ends that).
    priv fn _flush_open(self) {
        if !self._g.on {
            return
        }

        self._g.on = false
        var ai   = self._anchor()
        var skip = usize::MAX
        if ai != usize::MAX {
            var own = self._other_type_at()
            if own == null && !self._at_tu_anchor(self._g.at) {
                self._reanchor_group(ai)
                return
            }

            // A helper's own error (a static_assert of its body) keeps
            // clang's code and text: it is no template of the user's that
            // does not compile. Only its place moves, to the frame that
            // reached the helper; that frame is the primary now, not a note.
            self._g.at = self._g.notes[ai].at
            self._g.hl.clear()
            skip = ai
            // This one says all of it in words. Clang's own beginning, the
            // values it compared and the frames of the helpers add nothing
            if own != null {
                self._g.msg = self._g.msg[own..].copy()
                skip        = usize::MAX
                for var i = self._g.notes.size(); i > 0; --i {
                    if i - 1 <= ai || !self._g.notes[i - 1].frame {
                        self._g.notes.remove(i - 1)
                    }
                }
            }
        }

        self._emit_held()
        // Only an error is restated: a warning with the same note stays one.
        if !self._g.unready_name.is_empty() && self._g.code.severity() == DiagSeverity::Error {
            self._report_unready_constant()
        } else {
            self._replay(skip)
        }
    }

    priv fn _flush_all(self) {
        self._flush_open()
        self._emit_held()
    }

    priv fn _emit_held(self) {
        if self._held != &null {
            self._held->emit()
            @destroy self._held
            self._held    = &null
            self._held_at = SourceRange::invalid()
        }
    }

    /// The group as clang reported it, at clang's location, every note in
    /// order. A Kairo record it fails to copy adds the Kairo reason and
    /// the `const` fix (_explain_copy). Note `skip` is left out.
    priv fn _replay(self, skip: usize) {
        var *b = @create DiagBuilder(
            self.sink,
            self._g.code.copy(),
            self._g.at.start,
            self._g.msg.copy(),
        )

        if self._g.stays {
            b->stay_warning()
        }

        b->first(self._g.at)
        for var i: usize = 0; i < self._g.hl.size(); ++i {
            b->highlight(self._g.hl[i])
        }

        // No message on a fix-it: the edit is the whole message, and the
        // pretty form shows it inline as a diff.
        for var i: usize = 0; i < self._g.fixes.size(); ++i {
            var *fx = &self._g.fixes[i]
            var msg = ""
            if fx->text.size() == 0 {
                b->remove(fx->at, msg)
            } else {
                b->fix(fx->at, fx->text, msg)
            }
        }

        for var i: usize = 0; i < self._g.notes.size(); ++i {
            if i != skip {
                self._note_into(b, i)
            }
        }

        if self._g.explained() {
            b->note(
                f"'{self._g.why_rec}' cannot be copied from a const object or a temporary: {self._copy_cause()}",
            )

            self._explain_copy(b)
        }

        var hint = ClangDiagAdapter::_host_member_hint(self._g.msg)
        if !hint.is_empty() {
            b->note(hint)
        }

        b->emit()
        @destroy b
    }

    /// The note for C++ reaching into a Kairo value through a member of the
    /// standard library type it resembles (`msg` is clang's error), or "".
    priv static fn _host_member_hint(const msg: string) -> string {
        if (msg.starts_with("no member named ") && "' in 'builtin::Null<" in msg)
            || msg.starts_with(
                "indirection requires pointer operand ('::builtin::Null<",
            ) {
            return "a Kairo 'T?' is 'builtin::Null<T>' in C++: test it with 'is_null()', then read it with '__value()'"
        }

        return ""
    }

    priv fn _note_into(self, b: *DiagBuilder, i: usize) {
        var *n = &self._g.notes[i]
        if n->at.is_valid() {
            b->note(n->at.start, n->msg)->child_first(n->at)
        } else {
            b->note(n->msg)
        }
    }

    /// The note index of the frame to report the group at, or usize::MAX:
    /// the OUTERMOST instantiation frame (clang prints them innermost
    /// first) in a Kairo file of the user's, when the error itself is not
    /// in one. That frame is the Kairo code whose use of a C++ (or library)
    /// template made clang instantiate the body that does not compile; an
    /// error already in the user's Kairo code is reported where it is. So is
    /// a warning, _reanchor_group's text says the template does not compile.
    /// An error at the TU anchor is a helper's own, which the user's code
    /// reached by one call: the INNERMOST user frame, the call itself.
    priv fn _anchor(self) -> usize {
        var sev = self._g.code.severity()
        if !self.reanchor || (sev != DiagSeverity::Error && sev != DiagSeverity::Fatal) {
            return usize::MAX
        }

        // The tokens of a helper can stand on free bytes of the user's file, so
        // the place of this error, and of a frame inside a helper, says nothing
        if self._other_type_at() != null {
            var last   = usize::MAX
            var helper = "'" + LowerTargets::reserved_prefix()
            for var i: usize = 0; i < self._g.notes.size(); ++i {
                if !self._g.notes[i].frame {
                    continue
                }

                if self._g.notes[i].msg.find(helper) == null {
                    break
                }

                last = i
            }

            return last
        }

        if self._user_kairo(self._g.at) {
            return usize::MAX
        }

        var innermost = self._at_tu_anchor(self._g.at)
        var found     = usize::MAX
        for var i: usize = 0; i < self._g.notes.size(); ++i {
            if self._g.notes[i].frame && self._user_kairo(self._g.notes[i].at) {
                found = i
                if innermost {
                    break
                }
            }
        }

        return found
    }

    /// Where LowerTargets::other_type_text begins in the group's message
    priv fn _other_type_at(self) -> usize? {
        return self._g.msg.find(LowerTargets::other_type_text())
    }

    /// `r` is in a `.k` file outside the library roots, and is not where a
    /// TU's helpers sit: their tokens have no Kairo bytes of their own and
    /// are anchored at byte 0 of the file (EmitSink::tu_anchor), so an error
    /// in a helper's body, or a frame that names one, is no place of the user's.
    priv fn _user_kairo(self, r: SourceRange) -> bool {
        return self._user_file(r) && self.ksm->get_offset(r.start) != 0
    }

    /// `r` is byte 0 of a user's `.k` file: where a helper's tokens sit.
    priv fn _at_tu_anchor(self, r: SourceRange) -> bool {
        return self._user_file(r) && self.ksm->get_offset(r.start) == 0
    }

    /// `r` is in a `.k` file outside the library
    priv fn _user_file(self, r: SourceRange) -> bool {
        return r.is_valid() && self._in_kairo_source(r) && !self._in_library(r)
    }

    priv fn _in_library(self, r: SourceRange) -> bool {
        return ResourceLayout::is_under_any(
            self.lib_roots,
            self.ksm->get_filename(r),
        )
    }

    /// One error at the Kairo frame `ai` for the open group: clang's
    /// message as the reason, its location as a note, the frames folded
    /// into a count (all of them under --diag-cxx-chain). A group at the
    /// place of the held error is folded into that one.
    priv fn _reanchor_group(self, ai: usize) {
        var at = self._g.notes[ai].at
        if self._held != &null && self._held_at == at {
            self._held->note(
                self._g.at.start,
                f"C++ also reports: {self._g.msg}",
            )->child_first(self._g.at)

            if self.cxx_chain {
                for var i: usize = 0; i < self._g.notes.size(); ++i {
                    self._note_into(unwrap!(self._held), i)
                }
            }

            return
        }

        self._emit_held()
        var what      = ClangDiagAdapter::_frame_entity(self._g.notes[ai].msg)
        var explained = self._g.explained()
        var nocopy    = !explained && self._g.cannot_copy()
        var code      = DiagCode(DiagID::CL002E)
        var access    = self._access_reason()
        var reason = if access.is_empty() => self._g.msg.copy() else => access.copy()
        var text   = f"instantiating {what} here does not compile in C++: {reason}"
        var first  = at
        var on_arg = false
        if explained {
            code = DiagCode(DiagID::SC302E)
            text = f"'{self._g.why_rec}' cannot be copied here: instantiating {what} copies it from a const object or a temporary, and {self._copy_cause()}"
        } else if nocopy {
            // At the argument when the call's text gives it, else at the call.
            code = DiagCode(DiagID::SC182E)
            text = f"cannot copy a value of type '{self._g.nocopy_name}': {self._no_copy_cause()}"
            var arg = self._call_arg(at, self._g.notes[ai].arg_index)
            if arg.is_valid() {
                first  = arg
                on_arg = true
            }
        }

        var *b = @create DiagBuilder(
            self.sink,
            code,
            first.start,
            text,
        )

        b->first(first)
        if explained {
            self._explain_copy(b)
        }

        if nocopy {
            self._explain_no_copy(b, ai, what, first, on_arg)
        }

        var at_text = "the C++ error is here, in the template's body"
        if explained || nocopy {
            at_text = f"C++ reports: {self._g.msg}"
        }

        b->note(self._g.at.start, at_text)->child_first(self._g.at)
        var frames: usize = 0
        for var i: usize = 0; i < self._g.notes.size(); ++i {
            var frame = self._g.notes[i].frame
            if frame {
                frames += 1
            }

            if self.cxx_chain || (!frame && !explained && !nocopy) {
                self._note_into(b, i)
            }
        }

        if !explained && !nocopy && !access.is_empty() {
            self._note_hidden_ctor(b, access)
        }

        if frames > 1 && !self.cxx_chain {
            b->note(
                f"{frames} C++ instantiation steps lead from this use to the error; --diag-cxx-chain shows them",
            )
        }

        b->note(
            "C++ reports a template that does not compile once, at its first use: a later use of the same template fails for the same reason",
        )

        self._held    = b
        self._held_at = at
    }

    /// What the frame `msg` instantiates: "member function 'X::f'" of
    /// "in instantiation of member function 'X::f' requested here".
    priv static fn _frame_entity(const msg: string) -> string {
        var pre = "in instantiation of "
        var suf = " requested here"
        if msg.starts_with(pre) {
            var n = msg.size() - pre.size()
            if msg.ends_with(suf) && n > suf.size() {
                n -= suf.size()
            }

            return msg[pre.size()..pre.size() + n].copy()
        }

        return "a C++ template"
    }

    /// `msg` is one of clang's instantiation-context notes: the stack of
    /// template instantiations, default arguments, substitutions and
    /// implicit members that leads from the use to the error.
    priv static fn _is_frame(const msg: string) -> bool {
        return msg.starts_with("in instantiation of ")
            || msg.starts_with("while substituting ")
            || msg.starts_with("while checking ")
            || msg.starts_with("in evaluation of exception specification ")
            || msg.starts_with("during template argument deduction ")
            || msg.ends_with(" first required here")
            || msg.ends_with(" requested here")
    }

    /// Why the group's record has no copy from a const object, in the words
    /// Sema's SC182E uses for a Kairo record (LifecycleFacts::why_not_copyable).
    priv fn _no_copy_cause(self) -> string {
        if self._g.nocopy_by == CopyDeletedBy::Declared {
            return "its copy constructor is deleted"
        }

        if self._g.nocopy_by == CopyDeletedBy::Move {
            return "it declares a move constructor and no copy constructor"
        }

        return "a base or field of it cannot be copied"
    }

    /// The notes of an SC182E re-anchored at frame `ai`: why the call
    /// copies, the `.copy()` fix where the record copies itself and the
    /// argument (`first`, when `on_arg`) is known, the C++ function, and
    /// the record.
    priv fn _explain_no_copy(self,
                             b:          *DiagBuilder,
                             ai:         usize,
                             const what: string,
                             at:         SourceRange,
                             on_arg:     bool) {
        var rec = self._g.nocopy_name.copy()
        b->note(
            at.start,
            f"instantiating {what} here copies this argument in C++: a value passed by reference is borrowed, never moved, so the copy needs a copy constructor",
        )

        if on_arg && self._g.nocopy_self {
            var t = self.ksm->get_text(at)
            if ClangDiagAdapter::_bare_arg(t) {
                b->note(
                    at.end,
                    f"'{rec}' has a 'copy' method: write '{t}.copy()' for an explicit copy",
                )

                b->child_fix(
                    SourceRange(at.end, at.end),
                    ".copy()",
                    "copy it explicitly",
                )
            } else {
                b->note(
                    at.end,
                    f"'{rec}' has a 'copy' method: write '({t}).copy()' for an explicit copy",
                )

                b->child_fix(
                    SourceRange(at.start, at.start),
                    "(",
                    "copy it explicitly",
                )

                b->child_fix(
                    SourceRange(at.end, at.end),
                    ").copy()",
                    "copy it explicitly",
                )
            }
        }

        var cat = self._g.notes[ai].callee_at
        if cat.is_valid() {
            b->note(cat.start, cxx_body_copies())->child_first(cat)
        }

        if self._g.nocopy_at.is_valid() {
            b->note(self._g.nocopy_at.start, type_declared_here())->child_first(
                self._g.nocopy_at,
            )
        }
    }

    /// `t` reads as the receiver of a `.copy()` written after it: a name,
    /// a member, a call or an element. Anything else (`*p`, `a + b`) binds
    /// looser than `.copy()` and is wrapped.
    priv static fn _bare_arg(const t: string) -> bool {
        if t.is_empty() {
            return false
        }

        var depth: usize = 0
        for var i: usize = 0; i < t.size(); ++i {
            var c = t.data()[i]
            if c == ('(' as u8) || c == ('[' as u8) {
                depth += 1
                continue
            }

            if c == (')' as u8) || c == (']' as u8) {
                if depth == 0 {
                    return false
                }

                depth -= 1
                continue
            }

            if depth > 0 || is_ident_char(c) || c == ('.' as u8) || c == (':' as u8) {
                continue
            }

            // `->` only; a `-` or `>` alone is an operator.
            var arrow = (c == ('-' as u8) && i + 1 < t.size() && t.data()[i + 1] == ('>' as u8))
                || (c == ('>' as u8) && i > 0 && t.data()[i - 1] == ('-' as u8))
            if !arrow {
                return false
            }
        }

        return depth == 0
    }

    /// The Kairo argument `idx` of the call whose callee name starts at
    /// `at`, or its only argument when `idx` is u32::MAX; invalid when the
    /// text after the name is not a plain argument list. clang knows the
    /// call only by the place of its callee's name, so the list is read in
    /// the Kairo text: past the name (and generic arguments `<...>`), a
    /// `(`, then arguments split at commas outside brackets and literals.
    priv fn _call_arg(self, at: SourceRange, idx: u32) -> SourceRange {
        if !at.is_valid() || !self._in_kairo_source(at) {
            return SourceRange::invalid()
        }

        var res  = self.ksm->resolve(at.start)
        var kf   = (res.fid as FileID)
        var off  = res.offset
        var size = self.ksm->get_file_size(kf)
        if off >= size {
            return SourceRange::invalid()
        }

        var n = size - off
        if n > 4096 {
            n = 4096
        }

        var t        = self.ksm->get_text(self.ksm->get_range(kf, off, n))
        var i: usize = 0
        while i < t.size() && (is_ident_char(t.data()[i]) || t.data()[i] == (':' as u8)) {
            i += 1
        }

        if i < t.size() && t.data()[i] == ('<' as u8) {
            var ad: usize = 0
            while i < t.size() {
                var c = t.data()[i]
                i += 1
                if c == ('<' as u8) {
                    ad += 1
                } else if c == ('>' as u8) {
                    ad -= 1
                    if ad == 0 {
                        break
                    }
                } else if c == ('(' as u8) || c == (';' as u8) || c == ('{' as u8) {
                    return SourceRange::invalid()
                }
            }
        }

        while i < t.size() && ClangDiagAdapter::_is_space(t.data()[i]) {
            i += 1
        }

        if i >= t.size() || t.data()[i] != ('(' as u8) {
            return SourceRange::invalid()
        }

        i += 1
        var starts: [usize]
        var ends:   [usize]
        var depth:  usize   = 0
        var start           = i
        while i < t.size() {
            var c = t.data()[i]
            if c == ('"' as u8) || c == ('\x27' as u8) {
                i += 1
                while i < t.size() && t.data()[i] != c {
                    if t.data()[i] == ('\\' as u8) {
                        i += 1
                    }

                    i += 1
                }

                i += 1
                continue
            }

            if c == ('(' as u8) || c == ('[' as u8) || c == ('{' as u8) {
                depth += 1
            } else if (c == (')' as u8) || c == (']' as u8) || c == ('}' as u8)) && depth > 0 {
                depth -= 1
            } else if depth == 0 && (c == (',' as u8) || c == (')' as u8)) {
                starts.push(start)
                ends.push(i)
                start = i + 1
                if c == (')' as u8) {
                    break
                }
            }

            i += 1
        }

        var k = idx as usize
        if idx == u32::MAX {
            if starts.size() != 1 {
                return SourceRange::invalid()
            }

            k = 0
        }

        if k >= starts.size() {
            return SourceRange::invalid()
        }

        var a = starts[k]
        var e = ends[k]
        while a < e && ClangDiagAdapter::_is_space(t.data()[a]) {
            a += 1
        }

        while e > a && ClangDiagAdapter::_is_space(t.data()[e - 1]) {
            e -= 1
        }

        if e == a {
            return SourceRange::invalid()
        }

        return self.ksm->get_range(kf, off + a, e - a)
    }

    priv static fn _is_space(c: u8) -> bool {
        return c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) || c == ('\r' as u8)
    }

    /// The first Kairo record of the group whose copy from a const object
    /// is deleted (CopyFault::Deleted), read off `info`'s arguments. A C++
    /// record's copy is C++'s business, and stays clang's error.
    priv fn _note_no_copy(self, const info: clang::Diagnostic) {
        if self._g.nocopy_rd != &null {
            return
        }

        var c = clang_diag_copy_fault(info, CopyFault::Deleted)
        if c.rec == &null {
            return
        }

        var unsafe *csm = unsafe &info.getSourceManager()
        var name = kairo::std::from_std_string<string>(c.rec->getNameAsString())
        var at   = self._kairo_range_at(c.rec->getLocation(), csm, name.size())
        if !at.is_valid() || !self._in_kairo_source(at) {
            return
        }

        self._g.nocopy_rd = c.rec
        self._g.nocopy_qual = kairo::std::from_std_string<string>(
            c.rec->getQualifiedNameAsString(),
        )

        self._g.nocopy_name = name.copy()
        self._g.nocopy_by   = c.deleted_by
        self._g.nocopy_at   = at
        self._g.nocopy_self = clang_record_copies_itself(
            c.rec,
            f"{LowerTargets::ext_scope_prefix()}{name}",
        )
    }

    /// The first Kairo record among `info`'s arguments with a constructor
    /// that is not public (hidden_qual, hidden_at), read while clang's AST is
    /// alive: the frames that name it come before the candidate note whose
    /// substitution failure says the constructor is private.
    priv fn _note_private_ctor(self, const info: clang::Diagnostic) {
        if self._g.hidden_at.is_valid() {
            return
        }

        var c = clang_diag_copy_fault(info, CopyFault::PrivateCtor)
        if c.rec == &null || c.ctor == &null {
            return
        }

        var unsafe *csm = unsafe &info.getSourceManager()
        var name = kairo::std::from_std_string<string>(c.rec->getNameAsString())
        var at   = self._kairo_range_at(c.ctor->getLocation(), csm, name.size())
        if !at.is_valid() || !self._in_kairo_source(at) {
            return
        }

        self._g.hidden_qual = kairo::std::from_std_string<string>(
            c.rec->getQualifiedNameAsString(),
        )

        self._g.hidden_at = at
    }

    /// The access refusal behind a call with no viable function, or "": the
    /// group's only candidate was dropped by a substitution failure whose
    /// reason is a constructor that is not public. make_shared and
    /// emplace_back reach a Kairo `priv` constructor this way, through
    /// `std::__construct_at`'s SFINAE check, so clang's primary only says
    /// "no matching function"; make_unique calls the constructor directly
    /// and clang's primary is the access error itself. Any other failure,
    /// or several candidates, keeps clang's message.
    priv fn _access_reason(self) -> string {
        if !self._g.msg.starts_with("no matching function for call to ") {
            return ""
        }

        var reason       = ""
        var cands: usize = 0
        for var i: usize = 0; i < self._g.notes.size(); ++i {
            var *n = &self._g.notes[i]
            if n->frame || !n->msg.starts_with("candidate ") {
                continue
            }

            cands += 1
            var sf = find(n->msg, "substitution failure", 0)
            if sf == usize::MAX {
                continue
            }

            var at = find(
                n->msg,
                "calling a private constructor of class '",
                sf,
            )

            if at == usize::MAX {
                at = find(
                    n->msg,
                    "calling a protected constructor of class '",
                    sf,
                )
            }

            if at != usize::MAX {
                reason = n->msg[at..n->msg.size()].copy()
            }
        }

        return if cands == 1 => reason else => ""
    }

    /// The note at the Kairo constructor `access` (_access_reason) refuses,
    /// when the group found it (hidden_at) for the class the reason names.
    priv fn _note_hidden_ctor(self, b: *DiagBuilder, const access: string) {
        if !self._g.hidden_at.is_valid() || !access.ends_with("'") {
            return
        }

        var q = find(access, "'", 0)
        if q == usize::MAX || q + 2 > access.size() {
            return
        }

        var said = access[q + 1..access.size() - 1].copy()
        if said != self._g.hidden_qual {
            return
        }

        var level = if self._has(access, "protected") => "protected" else => "private"
        b->note(self._g.hidden_at.start, f"declared {level} here")->child_first(
            self._g.hidden_at,
        )
    }

    /// The function the frame just added names: where it is declared and,
    /// once the group's record that cannot be copied is known, which
    /// parameter takes it (ClangNote::arg_index). Read here, while clang's
    /// AST is alive.
    priv fn _note_callee(self, const info: clang::Diagnostic) {
        var unsafe *fd = clang_diag_function(info)
        if fd == &null || !info.hasSourceManager() || self._g.notes.is_empty() {
            return
        }

        var unsafe *csm = unsafe &info.getSourceManager()
        var nm = kairo::std::from_std_string<string>(fd->getNameAsString())
        var *n = &self._g.notes[self._g.notes.size() - 1]
        n->callee_at = self._kairo_range_at(fd->getLocation(), csm, nm.size())
        if self._g.nocopy_rd != &null {
            n->arg_index = clang_param_of_record(fd, self._g.nocopy_rd)
        }
    }

    /// Why the group's record copies only from a non-const lvalue.
    priv fn _copy_cause(self) -> string {
        var c    = self._g.why_ctor_rec.copy()
        var p    = self._g.why_param.copy()
        var tail = f"takes a non-const '{p}' (C++ '{c}({c}&)')"
        if self._g.why_field.is_empty() {
            return f"its copy constructor {tail} and it has no move constructor"
        }

        return f"its field '{self._g.why_field}' is a '{c}', whose copy constructor {tail} and which has no move constructor"
    }

    /// The Kairo fix on `b`: a note at the copy constructor and, where
    /// the parameter's Kairo text is its name, `const` inserted before it.
    priv fn _explain_copy(self, b: *DiagBuilder) {
        var p = self._g.why_param.copy()
        if self._g.why_param_at.is_valid() {
            b->insert(self._g.why_param_at.start, "const ", f"make '{p}' const")
        }

        b->note(
            self._g.why_ctor_at.start,
            f"the copy constructor of '{self._g.why_ctor_rec}' is declared here; with 'const {p}' it copies from const objects and temporaries too",
        )->child_first(self._g.why_ctor_at)
    }

    /// Fills unready_name and unready_at when `info` is the backend finding
    /// no initializer yet for an `eval` constant or field that Kairo source
    /// declares. A C++ variable, or a Kairo one that is not `eval`, has no
    /// value that is only late, and keeps the backend's words. The first call
    /// note after that one is the innermost: it names the function that reads.
    priv fn _note_unready_constant(self, const info: clang::Diagnostic, const msg: string) {
        if info.getID() == (clang::diag::note_constexpr_call_here as u32)
            && !self._g.unready_name.is_empty()
            && self._g.unready_by.is_empty() {
            self._g.unready_by = ClangDiagAdapter::_entered(msg)
            return
        }

        if info.getID() != (clang::diag::note_constexpr_var_init_unknown as u32)
            || info.getNumArgs() == 0
            || info.getArgKind(0) != clang::DiagnosticsEngine::ak_nameddecl {
            return
        }

        var unsafe *d = unsafe (info.getRawArg(0) as unsafe *const clang::NamedDecl)
        if d == &null {
            return
        }

        var unsafe *csm = unsafe &info.getSourceManager()
        var name = kairo::std::from_std_string<string>(d->getNameAsString())
        var at   = self._kairo_range_at(d->getLocation(), csm, name.size())
        if !at.is_valid() || !self._in_kairo_source(at) {
            return
        }

        var line = self.ksm->get_full_line(at.start)
        var col  = self.ksm->get_line_col(at.start).column
        if col == 0 || col - 1 > line.size() || !has_word(line[0..col - 1].copy(), "eval") {
            return
        }

        self._g.unready_name = name.copy()
        self._g.unready_at   = at
    }

    /// The function a call note enters: "gen" of "in call to 'gen<int>(1)'"
    /// and "m" of "in call to 'T().m(1)'". A quoted argument can hold any
    /// bracket, so such a note gives "a function"; so does a name the
    /// compiler made.
    priv static fn _entered(const msg: string) -> string {
        var i          = msg.size()
        var end        = i
        var depth: i32 = 0
        while i > 0 && !('"' in msg) {
            i -= 1
            var c = msg.data()[i]
            if c == (')' as u8) || c == ('>' as u8) {
                depth += 1
            } else if c == ('(' as u8) || c == ('<' as u8) {
                depth -= 1
                end = i
            } else if depth == 0 && end != msg.size() {
                var b = end
                while b > 0 && is_ident_char(msg.data()[b - 1]) {
                    b -= 1
                }

                if b < end && !has_at(msg, b, "__") {
                    return f"'{msg[b..end]}'"
                }

                break
            }
        }

        return "a function"
    }

    /// Where `name` is read from `at` on: its first whole-word occurrence on
    /// the line of `at` or inside parentheses opened there, else `at` (the
    /// read is in another function). The backend's location for the read
    /// does not map onto the Kairo text.
    priv fn _read_of(self, at: SourceRange, const name: string) -> SourceRange {
        var res  = self.ksm->resolve(at.start)
        var kf   = (res.fid as FileID)
        var off  = res.offset
        var size = self.ksm->get_file_size(kf)
        if off >= size {
            return at
        }

        var n = size - off
        if n > 512 {
            n = 512
        }

        var text         = self.ksm->get_text(self.ksm->get_range(kf, off, n))
        var end:   usize = 0
        var depth: i32   = 0
        for ; end < text.size(); ++end {
            var c = text.data()[end]
            if c == ('(' as u8) {
                depth += 1
            } else if c == (')' as u8) {
                depth -= 1
            } else if c == ('\n' as u8) && depth <= 0 {
                break
            }
        }

        // From 1: `at` may be the name a local declares, `eval K = f(m::K)`.
        var i = find_word(text[0..end].copy(), name, 1)
        return if i == usize::MAX => at else => self.ksm->get_range(kf, off + i, name.size())
    }

    /// The open group as one Kairo error at the read of the constant that is
    /// not compiled yet, with its declaration and the way out.
    priv fn _report_unready_constant(self) {
        var name = self._g.unready_name.copy()
        var by   = self._g.unready_by.copy()
        var at = if by.is_empty() => self._read_of(self._g.at, name) else => self._g.at
        var *b = @create DiagBuilder(
            self.sink,
            DiagCode(DiagID::SC001E),
            at.start,
            f"the constant '{name}' is not available yet where this code is compiled",
        )

        b->first(
            at,
            if by.is_empty() => "" else => f"through {by}, which reads '{name}'",
        )

        b->note(self._g.unready_at.start, named_declared_here(name))->child_first(
            self._g.unready_at,
        )

        b->note(
            f"return the value itself from an 'eval fn' and call that instead of reading '{name}'",
        )

        b->emit()
        @destroy b
    }

    /// Reads off one diagnostic of the open group whether it is about
    /// copying, and the first Kairo record among its arguments that copies
    /// only from a non-const lvalue (clang_diag_mutable_copy).
    priv fn _note_cause(self, const info: clang::Diagnostic, const msg: string) {
        if !self._g.on {
            return
        }

        if !self._g.about_copy {
            self._g.about_copy = self._has(msg, "construct")
                || self._has(msg, "initialization of")
                || self._has(msg, "overloaded '='")
                || self._has(msg, "Insertable")
                || self._has(msg, "copy")
                || self._has(msg, "move")
                || self._has(msg, "conversion")
        }

        if self._g.nocopy_said.is_empty() {
            self._g.nocopy_said = clang_deleted_copy_of(msg)
        }

        if !info.hasSourceManager() {
            return
        }

        self._note_unready_constant(info, msg)
        self._note_no_copy(info)
        self._note_private_ctor(info)
        if !self._g.why_rec.is_empty() {
            return
        }

        var c = clang_diag_mutable_copy(info)
        if c.ctor == &null || c.rec == &null {
            return
        }

        var unsafe *csm = unsafe &info.getSourceManager()
        var ctor_rec = kairo::std::from_std_string<string>(
            c.ctor->getParent()->getNameAsString(),
        )

        var ctor_at = self._kairo_range_at(
            c.ctor->getLocation(),
            csm,
            ctor_rec.size(),
        )

        // Only a Kairo record has a Kairo declaration to point at and fix.
        if !ctor_at.is_valid() || !self._in_kairo_source(ctor_at) {
            return
        }

        var unsafe *src  = clang_ctor_source(c.ctor)
        var        pname = "other"
        var        p_at  = SourceRange::invalid()
        if src != &null {
            var nm = kairo::std::from_std_string<string>(src->getNameAsString())
            if !nm.is_empty() {
                pname = nm.copy()
                p_at  = self._param_in_decl(ctor_at, nm)
            }
        }

        // The parameter's own name is the better place for the note: it is
        // what the fix changes.
        if p_at.is_valid() {
            ctor_at = p_at
        }

        self._g.why_rec = kairo::std::from_std_string<string>(
            c.rec->getNameAsString(),
        )

        self._g.why_ctor_rec = ctor_rec.copy()
        self._g.why_param    = pname.copy()
        self._g.why_ctor_at  = ctor_at
        self._g.why_param_at = p_at
        if c.field != &null {
            self._g.why_field = kairo::std::from_std_string<string>(
                c.field->getNameAsString(),
            )
        }
    }

    /// `loc` (its expansion) in Kairo terms, `len` bytes long, or invalid.
    priv fn _kairo_range_at(self,
                            loc: clang::SourceLocation,
                            csm: unsafe *const clang::SourceManager,
                            len: usize) -> SourceRange {
        if loc.isInvalid() || csm == &null {
            return SourceRange::invalid()
        }

        var dec = csm->getDecomposedExpansionLoc(loc)
        if self.main_locs != &null && dec.first == csm->getMainFileID() {
            return SourceRange::invalid()
        }

        var kf = self._kfid_of(dec.first, *csm)
        if kf == (u32::MAX as FileID) {
            return SourceRange::invalid()
        }

        return self._range_in_file(
            kf,
            dec.second as usize,
            if (len > 0) => (len) else => 1,
        )
    }

    /// Where the Kairo declaration starting on the line of `at` names its
    /// parameter `nm` (`nm:`, as a whole word, not already `const`), or
    /// invalid. The emitted constructor's tokens carry locations near, not
    /// exactly at, the Kairo tokens they come from, so the name is found in
    /// the Kairo text, up to the body's `{` or a `;`.
    priv fn _param_in_decl(self, at: SourceRange, const nm: string) -> SourceRange {
        if !at.is_valid() || nm.is_empty() {
            return SourceRange::invalid()
        }

        var res  = self.ksm->resolve(at.start)
        var kf   = (res.fid as FileID)
        var off  = res.offset as usize
        var col  = self.ksm->get_line_col(at.start).column
        var size = self.ksm->get_file_size(kf)
        if col == 0 || col - 1 > off || off >= size {
            return SourceRange::invalid()
        }

        off -= col - 1
        var n = size - off
        if n > 512 {
            n = 512
        }

        var text = self.ksm->get_text(self.ksm->get_range(kf, off, n))
        var m    = nm.size()
        for var i: usize = 0; i + m <= text.size(); ++i {
            var ch = text.data()[i]
            if ch == ('{' as u8) || ch == (';' as u8) {
                break
            }

            if !has_at(text, i, nm) {
                continue
            }

            if i > 0 && is_ident_char(text.data()[i - 1]) {
                continue
            }

            var j = i + m
            if j < text.size() && is_ident_char(text.data()[j]) {
                continue
            }

            while j < text.size() && text.data()[j] == (' ' as u8) {
                j += 1
            }

            if j >= text.size() || text.data()[j] != (':' as u8) {
                continue
            }

            if i >= 6 && has_at(text, i - 6, "const ") {
                return SourceRange::invalid()
            }

            return self.ksm->get_range(kf, off + i, m)
        }

        return SourceRange::invalid()
    }
}
