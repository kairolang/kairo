/// --- The Kairo Project ----------- Codegen/Backend/SemaAgreeReport.k --- ///
///
/// One finding of the Sema agreement pass in the form it is
/// reported, and that form as text, so the incremental cache can
/// keep a TU's findings beside its object and say them again
/// (Compiler/Spec/SemaAgreement.md).
///
///   A finding is the parts of its diagnostic: where, the message, the
///   label and the notes. The walk's run builds them once
///   (KairoInject::agree_report); the run that reuses the TU's object reads
///   them back and reports the same text at the same places.
///
///   The text names a file by its content, never by a FileID or a clang
///   location, which are one run's: size, hash and path. Reading it back
///   finds the file of this run with that content, the one at the same
///   path when several have it, so a checkout that moved still resolves,
///   and a file whose bytes changed does not: the offsets were its old
///   bytes'. Then the findings are not read at all, and the TU compiles.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::ASTContext::ASTContext
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Native::ObjCache::objcache_hash128_bytes
import Support::Ascii::{
    is_digit,
    parse_decimal,
    split,
    utf8_next,
}

/// A note under a finding. `labelled`: the note underlines `at`;
/// otherwise it only points at its start.
pub struct AgreeNote {
    pub var at:       SourceRange
    pub var labelled: bool        = false
    pub var text:     string
}

/// A deep copy of `n`.
pub fn agree_note_copy(const n: AgreeNote) -> AgreeNote {
    return AgreeNote { at: n.at, labelled: n.labelled, text: n.text.copy() }
}

/// One disagreement, as I012W says it.
pub struct AgreeFinding {
    /// Which check found it: `callee`.
    pub var kind:  string      = "callee"
    pub var at:    SourceRange
    pub var msg:   string
    pub var label: string
    pub var notes: [AgreeNote]
}

/// A deep copy of `f`.
pub fn agree_finding_copy(const f: AgreeFinding) -> AgreeFinding {
    var out = AgreeFinding {
        kind:  f.kind.copy(),
        at:    f.at,
        msg:   f.msg.copy(),
        label: f.label.copy(),
    }

    for var i: usize = 0; i < f.notes.size(); ++i {
        out.notes.push(agree_note_copy(f.notes[i]))
    }

    return out
}

/// The end of a label whose call the walk re-pointed at Kairo's choice.
pub fn agree_repaired_outcome() -> string {
    return "the call now goes to the declaration Kairo chose"
}

/// Whether `f` and `other` are one disagreement at one call.
priv fn _same_call(const f: AgreeFinding, const other: AgreeFinding) -> bool {
    return other.kind == f.kind && other.msg == f.msg && other.at.start.raw() == f.at.start.raw()
}

/// Whether `other` is a finding of `f`'s call that left it as clang
/// resolved it while `f` says it was re-pointed. A body written in several
/// TUs (an imported generic's, an inline one's) is walked in each, and one
/// TU may re-point a call another leaves; the engine says one of the two,
/// and its label must be the one that left it, as that TU's object runs
/// clang's choice.
pub fn agree_left_elsewhere(const f: AgreeFinding, const other: AgreeFinding) -> bool {
    return f.label.ends_with(agree_repaired_outcome())
        && !other.label.ends_with(agree_repaired_outcome())
        && _same_call(f, other)
}

/// Adds `f`, found by a TU's own walk, to `out`, whose first `n` are the
/// interface PCH's: a TU compiled without that PCH walks the PCH's bodies
/// itself, and a call both walked is one finding, left when either left it.
pub fn agree_add(@inout out: [AgreeFinding], n: usize, const f: AgreeFinding) {
    for var i: usize = 0; i < n; ++i {
        if !_same_call(out[i], f) {
            continue
        }

        if agree_left_elsewhere(out[i], f) {
            out[i].label = f.label.copy()
        }

        return
    }

    out.push(agree_finding_copy(f))
}

/// The first line of a TU's findings as text.
pub fn agree_text_magic() -> string {
    return "kairo-agree-findings 1"
}

/// Reports `f` into `ctx`'s sink.
pub fn agree_emit(ctx: *ASTContext, const f: AgreeFinding) {
    var b = ctx->diag_sink.report(
        DiagCode(DiagID::I012W),
        f.at.start,
        f.msg.copy(),
    )

    b.first(f.at, f.label)
    for var i: usize = 0; i < f.notes.size(); ++i {
        var *n = &f.notes[i]
        if n->labelled {
            b.note(n->at.start, n->text)->child_first(n->at)
        } else {
            b.note(n->at.start, n->text)
        }
    }

    b.emit()
}

/// `s` on one line: a line break in it would end its record.
priv fn _one_line(const s: string) -> string {
    var clean = true
    for var i: usize = 0; i < s.size(); ++i {
        if s.data()[i] == ('\n' as u8) || s.data()[i] == ('\r' as u8) {
            clean = false
            break
        }
    }

    if clean {
        return s.copy()
    }

    var out = ""
    for var i: usize = 0; i < s.size(); ++i {
        if s.data()[i] == ('\n' as u8) || s.data()[i] == ('\r' as u8) {
            out += " "
        } else {
            var e = utf8_next(s, i)
            out += s[i..e]
            i = e - 1
        }
    }

    return out
}

priv fn _base_name(const path: string) -> string {
    var at = path.size()
    while at > 0 && path.data()[at - 1] != ('/' as u8) && path.data()[at - 1] != ('\\' as u8) {
        at -= 1
    }

    return path[at..].copy()
}

/// The content hash of `fid`'s bytes, "" when they are not at hand.
priv fn _file_hash(sm: *SourceManager, fid: FileID) -> string {
    var buf? = sm->get_buffer(fid)
    if buf == null || !buf.is_valid() {
        return ""
    }

    return objcache_hash128_bytes(buf.data(), buf.size())
}

/// The files a TU's findings point into, each once, in the order
/// the text lists them.
class AgreeFiles {
    pub var fids:  [FileID]
    pub var lines: string   = ""
    pub var ok:    bool     = true

    /// " <file> <offset> <length>" for `r`, the file by its index here;
    /// `-` for the file of an invalid range.
    fn place(self, sm: *SourceManager, r: SourceRange) -> string {
        if !r.is_valid() {
            return " - 0 0"
        }

        var fid        = sm->get_fid(r.start)
        var idx: usize = self.fids.size()
        for var i: usize = 0; i < self.fids.size(); ++i {
            if self.fids[i] == fid {
                idx = i
                break
            }
        }

        if idx == self.fids.size() {
            var h = _file_hash(sm, fid)
            if h.is_empty() {
                self.ok = false
            }

            self.fids.push(fid)
            self.lines += f"file {sm->get_file_size(fid)} {h} {_one_line(sm->get_filename(fid))}\n"
        }

        return f" {idx} {sm->get_offset(r.start)} {r.size()}"
    }
}

/// `found` as text for the object stored under `key`, or "" when
/// a file one of them points into has no bytes at hand to identify
/// it by.
pub fn agree_encode(sm: *SourceManager, const key: string, const found: [AgreeFinding]) -> string {
    var files = AgreeFiles()
    var body  = ""
    for var i: usize = 0; i < found.size(); ++i {
        var *f = &found[i]
        body += "finding " + _one_line(f->kind) + files.place(sm, f->at) + "\n"
        body += "msg " + _one_line(f->msg) + "\n"
        body += "label " + _one_line(f->label) + "\n"
        for var k: usize = 0; k < f->notes.size(); ++k {
            var *n   = &f->notes[k]
            var flag = if (n->labelled) => ("1") else => "0"
            body += "note" + files.place(sm, n->at) + " " + flag + " " + _one_line(
                n->text,
            ) + "\n"
        }
    }

    if !files.ok {
        return ""
    }

    return agree_text_magic() + "\nO " + key + "\n" + files.lines + body + "end\n"
}

/// Whether `text` is the whole findings text of the object stored under
/// `key`.
pub fn agree_text_whole(const text: string, const key: string) -> bool {
    return text.starts_with(agree_text_magic() + "\nO " + key + "\n") && text.ends_with("\nend\n")
}

/// The next word of `line` from `at`, which moves past it and the space
/// after it.
priv fn _word(const line: string, @inout at: usize) -> string {
    var start = at
    while at < line.size() && line.data()[at] != (' ' as u8) {
        at += 1
    }

    var w = line[start..at].copy()
    if at < line.size() {
        at += 1
    }

    return w
}

/// The next word of `line` as a number. False when it is not all digits.
priv fn _number(const line: string, @inout at: usize, @inout out: u64) -> bool {
    var w = _word(line, &at)
    for var i: usize = 0; i < w.size(); ++i {
        if !is_digit(w.data()[i]) {
            return false
        }
    }

    out = parse_decimal(w)
    return !w.is_empty()
}

priv fn _rest(const line: string, at: usize) -> string {
    if at >= line.size() {
        return ""
    }

    return line[at..].copy()
}

/// The file of this run that has `size` bytes hashing to `hash` and is
/// named as `path`'s last component: the one at `path` when several do.
/// u32::MAX when none does.
priv fn _find_file(sm:         *SourceManager,
                   size:       usize,
                   const hash: string,
                   const path: string) -> FileID {
    var base         = _base_name(path)
    var best: FileID = u32::MAX as FileID
    var n            = sm->file_count()
    for var i: usize = 0; i < n; ++i {
        var fid = i as FileID
        if sm->get_file_size(fid) != size {
            continue
        }

        var name = sm->get_filename(fid)
        if _base_name(name) != base || _file_hash(sm, fid) != hash {
            continue
        }

        if name == path {
            return fid
        }

        if best == (u32::MAX as FileID) {
            best = fid
        }
    }

    return best
}

/// The range " <file> <offset> <length>" names, read from `line` at
/// `at`. False when it is not one, or names a file `fids` does not hold or
/// bytes past that file's end.
priv fn _read_place(sm:         *SourceManager,
                    fids:       [const FileID;],
                    const line: string,
                    @inout at:  usize,
                    @inout out: SourceRange) -> bool {
    var file     = _word(line, &at)
    var off: u64 = 0
    var len: u64 = 0
    if !_number(line, &at, &off) || !_number(line, &at, &len) {
        return false
    }

    if file == "-" {
        out = SourceRange::invalid()
        return true
    }

    var idx: u64   = 0
    var pos: usize = 0
    if !_number(file, &pos, &idx) || idx >= (fids.size() as u64) {
        return false
    }

    // Compared by subtraction: off + len of a damaged line can wrap.
    var fid  = fids[idx as usize]
    var size = sm->get_file_size(fid) as u64
    if off > size || len > size - off {
        return false
    }

    out = sm->get_range(fid, off as usize, len as usize)
    return true
}

/// the findings `text` holds (agree_encode's, whole for its key),
/// placed in this run's files. False, with `out` to be ignored,
/// when a file one of them points into is not among this run's with
/// the bytes it had: the text describes another source.
pub fn agree_decode(sm: *SourceManager, const text: string, @inout out: [AgreeFinding]) -> bool {
    var fids  = llvm::SmallVector<FileID, 8>()
    var lines = split(text, '\n' as u8, false)
    var open  = false
    var cur   = AgreeFinding{}
    for var li: usize = 0; li < lines.size(); ++li {
        var line       = lines[li].copy()
        var at:  usize = 0
        var tag        = _word(line, &at)
        if tag == "file" {
            var size: u64 = 0
            if !_number(line, &at, &size) {
                return false
            }

            var hash = _word(line, &at)
            var fid  = _find_file(sm, size as usize, hash, _rest(line, at))
            if fid == (u32::MAX as FileID) {
                return false
            }

            fids.push_back(fid)
        } else if tag == "finding" {
            if open {
                out.push(cur)
            }

            cur      = AgreeFinding{}
            open     = true
            cur.kind = _word(line, &at)
            if !_read_place(
                sm,
                Slice<const FileID>(fids.data(), fids.size()),
                line,
                &at,
                &cur.at,
            ) {
                return false
            }
        } else if tag == "msg" && open {
            cur.msg = _rest(line, at)
        } else if tag == "label" && open {
            cur.label = _rest(line, at)
        } else if tag == "note" && open {
            var n = AgreeNote{}
            if !_read_place(
                sm,
                Slice<const FileID>(fids.data(), fids.size()),
                line,
                &at,
                &n.at,
            ) {
                return false
            }

            n.labelled = _word(line, &at) == "1"
            n.text     = _rest(line, at)
            cur.notes.push(n)
        }
    }

    if open {
        out.push(cur)
    }

    return true
}
