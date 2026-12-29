/// --- The Kairo Project ---------------------- Codegen/Sink/HashSink.k --- ///
///
/// EmitSink that hashes what it is given: the incremental object
/// cache's view of one TU's stream (Compiler/Spec/Incremental.md#object-key).
///
///   The stream a TU's fill writes is everything clang is given to compile
///   it apart from the headers and the options: its own bodies, every
///   interface entry and body of another module its plan names (only
///   those: a plan names what the TU uses), its tier-3 instantiations and
///   `extern template`s, and every fact Sema and the lowerings inferred
///   (they change the C++ the emitters write). Hashing that stream instead
///   of a list of Kairo-level facts is what makes the key cover inferred
///   facts without naming them.
///
///   Each token goes in as its spelling and a separator: C++ tokens never
///   hold a raw newline, so the byte string reads back as one token list
///   and two streams hash alike only when they are the same tokens.
///   Directives (`#include <...>`, a text sink's lines) are tagged so they
///   never alias a token.
///
///   With debug info (`paths`) the object's line tables hold the
///   tokens' positions, so each anchored token adds its file and
///   line:column: an edit that moves a declaration recompiles what records
///   its line, and one that moves nothing does not. Line starts are
///   computed here from the file's bytes, once per file per sink, because
///   SourceManager::get_line_col builds a Path (a stat) per call.
///
///   It also notes which files the anchored tokens came from (files()):
///   the modules and headers the stream draws on, from which ObjectCache
///   decides which header files the TU's key holds.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "string.h"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import Codegen::Sink::EmitSink::EmitSink
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Native::ObjCache::objcache_hash128
import Support::FileIO::RecordedPaths::RecordedPaths
import Support::FileIO::VirtualFileManager::VirtualFileManager
import Token::Token::Token
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenText::TokenText

pub class HashSink derives EmitSink {
    priv var _sm:  *SourceManager
    priv var _tcm: *TokenCacheManager
    /// The form a file's path has in the object, for a stream whose tokens
    /// are hashed with their positions; null for any other
    priv var _paths:      *RecordedPaths?
    priv var _unanchored: bool            = false
    /// Bytes not folded into _acc yet; folded every MiB, so a TU's stream
    /// never sits in memory whole (the compiler's largest is tens of MiB of
    /// text, times every worker). Where a fold falls is part of the digest.
    priv var _buf:    string = ""
    priv var _acc:    string = ""
    priv var _tokens: usize  = 0
    /// -g only: per fid, the index into _starts (-1 unseen), and each
    /// seen file's line starts.
    priv var _fid_ix: [i64]
    priv var _starts: [[u32]]
    /// Per seen file (as _starts): the line its last located token was on.
    priv var _last: [u32]
    /// Per fid: 1 once a token anchored in that file went into the stream
    /// (files()). Which modules (and headers) the stream draws on decides
    /// which header files the TU's key holds (ObjectCache::tu_headers).
    priv var _seen: [u8]
    /// The position the last anchored token started at and what it resolved
    /// to: a spelled fragment puts all its tokens on one anchor.
    priv var _at:  SourceLocation
    priv var _res: VirtualFileManager::SegmentResolve
    /// By clang token kind: a punctuator's or keyword's spelling, "" until
    /// the stream holds one. Made per token, each would be an allocation.
    priv var _words: [string]
    /// A call of the stream asks for its place (EmitSink::ask_place): a
    /// digest without the tokens' positions is no key for it
    pub var asks_place: bool = false

    pub fn HashSink(self, sm: *SourceManager, tcm: *TokenCacheManager, paths: *RecordedPaths?) {
        self._sm    = sm
        self._tcm   = tcm
        self._paths = paths
        self._at    = SourceLocation::invalid()
        self._res   = sm->resolve(self._at)
        for var k: u32 = 0; k < ((clang::tok::NUM_TOKENS as u16) as u32); ++k {
            self._words.push("")
        }
    }

    /// The stream's hash, 32 hex digits. Call once, after the fill.
    pub fn digest(self) -> string {
        self._fold()
        return self._acc.copy() + f"-{self._tokens}"
    }

    pub fn token_count(self) -> usize {
        return self._tokens
    }

    /// Every file an anchored token of the stream came from, ascending.
    pub fn files(self) -> [u32] {
        var out: [u32]
        for var i: usize = 0; i < self._seen.size(); ++i {
            if self._seen[i] != (0 as u8) {
                out.push(i as u32)
            }
        }

        return out
    }

    override fn create(self, t: Token) -> bool {
        self._tok(*TokenText::resolve(t, self._tcm).get_text(), t.range)
        return true
    }

    override fn create_ident(self, at: SourceRange, const spelling: string) -> bool {
        self._tok(spelling, at)
        return true
    }

    override fn punct(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        var unsafe *p = clang::tok::getPunctuatorSpelling(k)
        if p == &null {
            self.ice_at(at, "HashSink::punct: kind has no punctuator spelling")
        }

        self._tok(*self._word(k, unsafe (p as unsafe *const u8)), at)
        return true
    }

    override fn keyword(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        var unsafe *kw = clang::tok::getKeywordSpelling(k)
        if kw == &null {
            self.ice_at(at, "HashSink::keyword: kind is not a keyword")
        }

        self._tok(*self._word(k, unsafe (kw as unsafe *const u8)), at)
        return true
    }

    override fn literal(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        self._tok(*TokenText::from_range(at, self._sm).get_text(), at)
        return true
    }

    override fn create_int(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self._tok(cxx_v, at)
        return true
    }

    override fn create_str(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self._tok(cxx_v, at)
        return true
    }

    override fn create_char(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self._tok(cxx_v, at)
        return true
    }

    override fn directive(self, at: SourceRange, const text: string) -> bool {
        self._buf += "\n#d "
        self._buf += text
        self._buf += "\n"
        return true
    }

    /// TokenSink enters these ahead of the stream; they are part of what
    /// clang compiles.
    override fn system_header(self, at: SourceRange, const name: string) -> bool {
        self._buf += "\n#s "
        self._buf += name
        self._buf += "\n"
        return true
    }

    override fn ask_place(self) {
        self.asks_place = true
    }

    override fn unanchored(self, on: bool) {
        self._unanchored = on
    }

    override fn is_unanchored(self) -> bool {
        return self._unanchored
    }

    /// `k`'s spelling, read from clang's `p` the first time.
    priv fn _word(self, k: clang::tok::TokenKind, p: unsafe *const u8) -> *const string {
        var *w = &self._words[(k as u16) as usize]
        if w->is_empty() {
            *w = string(unsafe (p as *const u8))
        }

        return w
    }

    priv fn _tok(self, const s: string, at: SourceRange) {
        self._tokens += 1
        self._buf += s
        // An unanchored token takes an arena location, which is a pure
        // function of the stream already hashed: nothing to add.
        if !self._unanchored {
            if at.start != self._at {
                self._at  = at.start
                self._res = self._sm->resolve(at.start)
                if self._res.fid != usize::MAX {
                    while self._seen.size() <= self._res.fid {
                        self._seen.push(0 as u8)
                    }

                    self._seen[self._res.fid] = (1 as u8)
                }
            }

            if self._paths != &null {
                self._put_where(self._res, unwrap!(self._paths))
            }
        }

        self._buf += "\n"
        if self._buf.size() >= 1048576 {
            self._fold()
        }
    }

    priv fn _fold(self) {
        if self._buf.size() == 0 && self._acc.size() > 0 {
            return
        }

        self._acc += self._buf
        self._acc = objcache_hash128(kairo::sref(self._acc))
        self._buf.clear()
    }

    /// Appends ` @<file>:<line>:<col>` to _buf; a file is named once, when
    /// first seen, and by its index in first-seen order after that, which
    /// the stream already orders.
    ///
    /// Written into _buf digit by digit: this runs once per anchored token
    /// of every TU's stream, and a formatted temporary per token was a
    /// tenth of the fill.
    priv fn _put_where(self, res: VirtualFileManager::SegmentResolve, paths: *RecordedPaths) {
        if res.fid == usize::MAX {
            self._buf += " @-"
            return
        }

        var fid   = res.fid
        var named = ""
        while self._fid_ix.size() <= fid {
            self._fid_ix.push(-1 as i64)
        }

        if self._fid_ix[fid] < 0 {
            self._fid_ix[fid] = (self._starts.size() as i64)
            self._starts.push(self._line_starts(fid as u32))
            self._last.push(0 as u32)
            named = "=" + paths->of(self._sm->get_filename(fid as u32))
            // the debug info's lines and files follow the line directives,
            // which no token of the stream holds
            var *marks? = self._sm->line_marks(fid as u32)
            if marks != &null {
                for const *m in *marks {
                    named += f"|{m->line}>{m->next} {paths->of(m->path)}"
                }
            }
        }

        var ix  = (self._fid_ix[fid] as usize)
        var *st = &self._starts[ix]
        var off = (res.offset as u32)
        // The last line start at or before the offset. A file's tokens
        // mostly come in source order, so the line the previous one was on
        // is tried before the search.
        var lo = (self._last[ix] as usize)
        if (*st)[lo] > off || (lo + 1 < st->size() && (*st)[lo + 1] <= off) {
            lo = 0
            var hi: usize = st->size()
            while lo + 1 < hi {
                var mid = (lo + hi) / 2
                if (*st)[mid] <= off {
                    lo = mid
                } else {
                    hi = mid
                }
            }

            self._last[ix] = (lo as u32)
        }

        var col = off - (*st)[lo]
        self._buf += " @"
        self._put_dec(ix)
        self._buf += named
        self._buf.push(':' as u8)
        self._put_dec(lo + 1)
        self._buf.push(':' as u8)
        self._put_dec((col as usize) + 1)
    }

    /// `v` in decimal onto _buf.
    priv fn _put_dec(self, v: usize) {
        if v >= 10 {
            self._put_dec(v / 10)
        }

        self._buf.push(('0' as u8) + ((v % 10) as u8))
    }

    priv fn _line_starts(self, fid: u32) -> [u32] {
        var out: [u32]
        out.push(0 as u32)
        var buf? = self._sm->get_buffer(fid)
        if buf == null || !buf.is_valid() {
            return out
        }

        // memchr, not a byte loop: every sink scans each file its stream
        // draws on, and a TU's stream draws on hundreds.
        var unsafe *p   = (buf.data() as unsafe *const u8)
        var unsafe *end = p + buf.size()
        var unsafe *cur = p
        while cur < end {
            const unsafe *hit = memchr(cur, '\n' as i32, (end - cur) as usize)
            if hit == &null {
                break
            }

            cur = unsafe (hit as unsafe *const u8) + 1
            out.push((cur - p) as u32)
        }

        return out
    }
}
