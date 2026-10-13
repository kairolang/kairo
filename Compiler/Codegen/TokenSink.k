/// --- The Kairo Project ----------------------- Codegen/TokenSink.k ------ ///
///
///   \brief THE place clang::Token is constructed. Emitters call the EmitSink
///          accumulators; nothing else in the compiler builds a clang token.
///
///   \par The three families, and why they are three
///     What separates them is NOT whether the C++ spelling matches the Kairo
///     bytes. It is whether clang ever READS those bytes:
///
///       punctuators   spelling comes from the KIND          length is free
///       ident/keyword spelling comes from the IdentifierInfo length is free
///       literals      spelling is getCharacterData(loc) +    length IS the
///                     getLength() bytes                      spelling
///
///     A token's length is CARET GEOMETRY, not spelling. That is what lets
///     `fn` become kw_auto with length 2, and what lets a preamble token
///     spelled `class` borrow a Kairo class name's span: nothing reads the
///     bytes, so the caret lands on what the user wrote.
///
///   \par Locations are any registered fid
///     A preamble declaration for `geo::vec::Vec2` borrows Vec2's own span,
///     which lives in another file. ClangLocMap::rebind registers EVERY
///     Kairo fid before this sink exists, so a location is translated
///     through the map (one resolve, one add) rather than through a single
///     per-file delta. Out-of-map is an emitter bug: ICE, never clamp.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE.txt
///   SPDX-License-Identifier: Apache-2.0 WITH KAIRO-RUNTIME-EXCEPTION
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Basic/SourceManager.h";
ffi "c++" import "clang/Basic/SourceLocation.h";
ffi "c++" import "clang/Basic/TokenKinds.h";
ffi "c++" import "clang/Lex/Preprocessor.h";
ffi "c++" import "clang/Lex/Token.h";

import Memory::ArenaAllocator::*;
import Memory::ArenaList::*;
import Location::SourceLocation::*;
import Location::SourceRange::*;
import Token::Token::*;
import Token::TokenKind::*;
import Interop::Clang::ClangLocMap::*;
import Codegen::EmitSink::*;

/// One divergent-literal token awaiting its real ExpansionLoc. Recorded at
/// emit time (phase 1), consumed by patch_pending (phase 2).
struct PendingArenaTok {
    var tok_index: usize;           ///< index into _tokens
    var arena_off: u32;             ///< offset of the C++ spelling in _arena_text
    var arena_len: u32;             ///< length of the C++ spelling
    var kro_start: SourceLocation;  ///< .kro expansion start
    var kro_len:   u32;             ///< .kro span length
}

class TokenSink derives EmitSink {
    priv var _pp:     obs::<clang::Preprocessor>;
    priv var _csm:    obs::<clang::SourceManager>;
    priv var _locmap: obs::<ClangLocMap>;
    priv var _cfid:   clang::FileID;   ///< clang FileID of the TU being emitted
    priv var _kfid:   FileID;          ///< Kairo fid of the TU being emitted
    priv var _kbase:  u32 = 0;         ///< Kairo raw loc of byte 0 of this file (eof anchor)
    priv var _ksize:  u32 = 0;

    priv var _tokens:  ArenaList::<clang::Token>;
    priv var _pending: ArenaList::<PendingArenaTok>;

    priv var _arena_text: libcxx::string;
    priv var _dedup:      libcxx::unordered_map::<libcxx::string, u32>;
    /// Kairo raw locations already given to a borrowed token. A second token
    /// at one of them moves within its anchor, or to the arena: see _claim.
    priv var _used:       libcxx::unordered_set::<u32>;
    priv var _sealed:     bool = false;
    /// System headers the stream needs (system_header), for KairoInject to
    /// enter ahead of it: a token stream has no line for an #include.
    pub var system_headers: vec::<string>;

    fn TokenSink(self, pp: *clang::Preprocessor, csm: *clang::SourceManager,
                 locmap: *ClangLocMap, cfid: clang::FileID, kfid: FileID, ksize: u32,
                 arena: *ArenaAllocator) {
        ICE_IF(locmap == &null, "TokenSink: no ClangLocMap");
        ICE_IF(!locmap->ready(), "TokenSink: ClangLocMap not rebound; construct the sink inside the action window");
        self._pp     = pp;
        self._csm    = csm;
        self._locmap = locmap;
        self._cfid   = cfid;
        self._kfid   = kfid;
        self._kbase  = locmap->kairo_base(kfid);
        self._ksize  = ksize;

        self._tokens.set_allocator(arena, 512);
        self._pending.set_allocator(arena, 64);
        self._arena_text.reserve(4096);
    }

    /// # Conversions

    /// Kairo punctuator/operator TokenKind -> clang punctuator kind. 1:1,
    /// lexical, no judgement. clang::tok::unknown for anything unmapped.
    fn conv_kind(self, k: TokenKind) -> clang::tok::TokenKind {
        switch k {
            case TokenKind::OpLParen           { return clang::tok::l_paren;        }
            case TokenKind::OpRParen           { return clang::tok::r_paren;        }
            case TokenKind::OpLBrace           { return clang::tok::l_brace;        }
            case TokenKind::OpRBrace           { return clang::tok::r_brace;        }
            case TokenKind::OpLSquare          { return clang::tok::l_square;       }
            case TokenKind::OpRSquare          { return clang::tok::r_square;       }
            case TokenKind::OpSemicolon        { return clang::tok::semi;           }
            case TokenKind::OpComma            { return clang::tok::comma;          }
            case TokenKind::OpColon            { return clang::tok::colon;          }
            case TokenKind::OpColonColon       { return clang::tok::coloncolon;     }
            case TokenKind::OpDot              { return clang::tok::period;         }
            case TokenKind::OpArrow            { return clang::tok::arrow;          }
            case TokenKind::OpEllipsis         { return clang::tok::ellipsis;       }
            case TokenKind::OpPlus             { return clang::tok::plus;           }
            case TokenKind::OpMinus            { return clang::tok::minus;          }
            case TokenKind::OpStar             { return clang::tok::star;           }
            case TokenKind::OpSlash            { return clang::tok::slash;          }
            case TokenKind::OpPercent          { return clang::tok::percent;        }
            case TokenKind::OpPlusPlus         { return clang::tok::plusplus;       }
            case TokenKind::OpMinusMinus       { return clang::tok::minusminus;     }
            case TokenKind::OpEqualEqual       { return clang::tok::equalequal;     }
            case TokenKind::OpExclaimEqual     { return clang::tok::exclaimequal;   }
            case TokenKind::OpLess             { return clang::tok::less;           }
            case TokenKind::OpGreater          { return clang::tok::greater;        }
            case TokenKind::OpLessEqual        { return clang::tok::lessequal;      }
            case TokenKind::OpGreaterEqual     { return clang::tok::greaterequal;   }
            case TokenKind::OpLessEqualGreater { return clang::tok::spaceship;      }
            case TokenKind::OpAmpAmp           { return clang::tok::ampamp;         }
            case TokenKind::OpPipePipe         { return clang::tok::pipepipe;       }
            case TokenKind::OpExclaim          { return clang::tok::exclaim;        }
            case TokenKind::OpAmp              { return clang::tok::amp;            }
            case TokenKind::OpPipe             { return clang::tok::pipe;           }
            case TokenKind::OpCaret            { return clang::tok::caret;          }
            case TokenKind::OpTilde            { return clang::tok::tilde;          }
            case TokenKind::OpLessLess         { return clang::tok::lessless;       }
            case TokenKind::OpGreaterGreater   { return clang::tok::greatergreater; }
            case TokenKind::OpEqual            { return clang::tok::equal;          }
            case TokenKind::OpPlusEqual        { return clang::tok::plusequal;      }
            case TokenKind::OpMinusEqual       { return clang::tok::minusequal;     }
            case TokenKind::OpStarEqual        { return clang::tok::starequal;      }
            case TokenKind::OpSlashEqual       { return clang::tok::slashequal;     }
            case TokenKind::OpPercentEqual     { return clang::tok::percentequal;   }
            case TokenKind::OpAmpEqual         { return clang::tok::ampequal;       }
            case TokenKind::OpPipeEqual        { return clang::tok::pipeequal;      }
            case TokenKind::OpCaretEqual       { return clang::tok::caretequal;     }
            case TokenKind::AtVoid             { return clang::tok::kw_void;        }
            default { return clang::tok::unknown; }
        }
    }

    /// Kairo loc -> clang loc, any registered fid. Invalid means an
    /// unregistered fid (loaded after rebind) or a synthesized node whose
    /// lowered-from range was never stamped: emitter bug, ICE.
    priv fn _loc(self, loc: SourceLocation) -> clang::SourceLocation {
        ICE_IF(!loc.is_valid(), "TokenSink: invalid Kairo location; a synthesized node must carry its lowered-from range");
        var c = self._locmap->to_clang(loc);
        if (c.isInvalid()) { self.ice_at(SourceRange::from_bounds(loc, u32(1)), f"TokenSink: Kairo loc {loc.raw()} maps to no clang location (fid loaded after rebind?)"); }
        return c;
    }

    /// The bytes at \p loc in whichever registered file it lives in.
    priv fn _bytes(self, loc: SourceLocation, len: u32) -> llvm::StringRef {
        var cloc = self._loc(loc);
        var dec  = self._csm->getDecomposedLoc(cloc);
        var buf  = self._csm->getBufferData(dec.first);
        if (static_cast::<usize>(dec.second) + static_cast::<usize>(len) > buf.size()) { self.ice_at(SourceRange::from_bounds(loc, len), "TokenSink: span runs past the end of its buffer"); }
        return buf.substr(static_cast::<usize>(dec.second), static_cast::<usize>(len));
    }

    /// # EmitSink primitives

    override fn create(self, t: Token) -> bool {
        var len = t.range.size();
        if t.kind == TokenKind::LitIdentifier {
            return self._ident_from_bytes(t.range.start, len);
        }
        if (is_keyword(t.kind)) { self.ice_at(t.range, "TokenSink::create on a keyword token; emit it deliberately (kw_*) or let Lower/ rewrite it into a name"); }
        if ((!is_punctuator(t.kind)) && (!is_operator(t.kind)) && (t.kind != TokenKind::AtVoid)) { self.ice_at(t.range, "TokenSink::create accepts identifiers, punctuators and operators only"); }
        var k = self.conv_kind(t.kind);
        if (k == clang::tok::unknown) { self.ice_at(t.range, "TokenSink::create: no clang punctuator for this Kairo token kind; a Lower/ pass left an unlowered Kairo-only operator in the tree"); }
        return self._punct(k, t.range.start, len);
    }

    override fn create_ident(self, at: SourceRange, spelling: string) -> bool {
        var ns = std::string_to_nstring(spelling);
        return self._ident_lit(llvm::StringRef(ns.raw(), ns.size()), at.start, at.size());
    }

    override fn punct(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        return self._punct(k, at.start, at.size());
    }

    /// Kind AND IdentifierInfo: parser paths that call getIdentifierInfo()
    /// on a keyword would get null with the kind alone.
    override fn keyword(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        var kws = clang::tok::getKeywordSpelling(k);
        if (kws == &null) { self.ice_at(at, "TokenSink::keyword: kind is not a keyword"); }
        return self._ident_lit(llvm::StringRef(kws, libcxx::strlen(kws)), at.start, at.size());
    }

    /// Borrowed literal: clang reads getLength() bytes at getLocation(), so
    /// the span must be the real spelling.
    override fn literal(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        var bytes = self._bytes(at.start, at.size());
        var t = self._tokens.slot();
        t->startToken();
        t->setKind(k);
        var loc = self._loc(at.start);
        self._pp->CreateString(bytes, *t, loc, loc);
        return true;
    }

    override fn create_int(self, at: SourceRange, cxx: ref!(nstring)) -> bool {
        return self._arena_tok(clang::tok::numeric_constant, at, cxx);
    }

    /// \p cxx INCLUDES the quotes.
    override fn create_str(self, at: SourceRange, cxx: ref!(nstring)) -> bool {
        return self._arena_tok(clang::tok::string_literal, at, cxx);
    }

    /// Recorded, not emitted (system_headers); once per header.
    override fn system_header(self, at: SourceRange, name: string) -> bool {
        for var i: usize = 0; i < self.system_headers.size(); ++i {
            if self.system_headers[i] == name { return true; }
        }
        self.system_headers.push_back(name);
        return true;
    }

    /// End of stream. Zero length, anchored on the file's last byte.
    fn eof(self) -> bool {
        var last = self._kbase + self._ksize;
        if last > self._kbase { last = last - 1; }
        var t = self._tokens.slot();
        t->startToken();
        t->setKind(clang::tok::eof);
        t->setLocation(self._locmap->to_clang(self._locmap_loc(last)));
        t->setLength(0);
        return true;
    }

    /// A raw loc in THIS file as a SourceLocation. Only eof() needs it.
    priv fn _locmap_loc(self, raw: u32) -> SourceLocation {
        var base = self._locmap->kairo_base(self._kfid);
        var off  = static_cast::<usize>(raw - base);
        return self._locmap->ksm_loc(self._kfid, off);
    }

    /// # Construction internals

    /// \brief a location for a borrowed token anchored at [\p loc, +\p len):
    ///        \p loc itself when free, else the first free byte after it in
    ///        the same file, else invalid. Then the token must be an arena
    ///        token with its own expansion location.
    ///
    /// \details every token of one spell() string shares its anchor, so
    ///          `decltype(sizeof(0))` was seven tokens at ONE location. Clang
    ///          splices an annotation back into its backtracking cache by
    ///          searching for the token whose location equals the
    ///          annotation's start (Preprocessor::AnnotatePreviousCachedTokens).
    ///          With duplicates it matched the wrong one and corrupted the
    ///          stream, so any constructor taking a usize would fail
    ///          ("expected function body after function declarator"): the
    ///          constructor-declarator check is a tentative parse, and it
    ///          annotates `decltype(...)`. A unique location per token is
    ///          the invariant; the caret still covers the same Kairo bytes.
    ///
    ///          Moving within the anchor comes before the arena: an arena
    ///          token is a MACRO location, and clang warns when the two halves
    ///          of a pair it checks (the `(` `{` opening a statement
    ///          expression) sit in different expansion contexts.
    ///
    ///          Past the anchor, the search walks on through the SAME file:
    ///          synthesized code reuses one source range for many nodes (an
    ///          f-string's whole lowering hangs off its literal), so a 1-byte
    ///          anchor is routinely taken, and landing a few bytes late keeps
    ///          the token a file location, and then backward from the anchor.
    ///          The file's own buffer bounds both, since the raw space runs on
    ///          into the neighbouring fids.
    priv fn _claim(self, loc: SourceLocation, len: u32) -> SourceLocation {
        var dec   = self._csm->getDecomposedLoc(self._loc(loc));
        var avail = self._csm->getBufferData(dec.first).size() - static_cast::<usize>(dec.second);
        for var i: usize = 0; i < avail; ++i {
            var at  = loc.advance(i);
            var raw = at.raw();
            if self._used.find(raw) != self._used.end() { continue; }
            self._used.insert(raw);
            return at;
        }
        // Then backward: a closer anchored near the end of a small file
        // finds every later byte taken by its own opener's run.
        var before = static_cast::<usize>(dec.second);
        for var i: usize = 1; i <= before; ++i {
            var at  = loc.with_offset(0 - static_cast::<i64>(i));
            var raw = at.raw();
            if self._used.find(raw) != self._used.end() { continue; }
            self._used.insert(raw);
            return at;
        }
        return SourceLocation::invalid();
    }

    /// The caret length left for a token moved \p at - \p loc bytes into
    /// its anchor: the rest of the anchor, never zero.
    priv fn _rest(self, loc: SourceLocation, at: SourceLocation, len: u32) -> u32 {
        var moved = at.raw() - loc.raw();
        if moved >= len { return 1; }
        return len - moved;
    }

    priv fn _punct(self, k: clang::tok::TokenKind, loc: SourceLocation, len: u32) -> bool {
        var at = self._claim(loc, len);
        if !at.is_valid() {
            var p  = clang::tok::getPunctuatorSpelling(k);
            if (p == &null) { self.ice_at(SourceRange::from_bounds(loc, len), "TokenSink::_punct: kind has no punctuator spelling"); }
            var ns = nstring(p, libcxx::strlen(p));
            return self._arena_tok(k, SourceRange::from_bounds(loc, len), ns);
        }
        var t = self._tokens.slot();
        t->startToken();
        t->setKind(k);
        t->setLocation(self._loc(at));
        t->setLength(self._rest(loc, at, len));
        return true;
    }

    priv fn _ident_from_bytes(self, loc: SourceLocation, len: u32) -> bool {
        return self._ident_lit(self._bytes(loc, len), loc, len);
    }

    priv fn _ident_lit(self, name: llvm::StringRef, loc: SourceLocation, len: u32) -> bool {
        var at = self._claim(loc, len);
        if !at.is_valid() {
            // Clang reads an identifier's spelling from its IdentifierInfo,
            // and TokenLexer re-kinds it from the same (`decltype` becomes
            // kw_decltype), so the arena copy only buys the location.
            var ns = nstring(name.data(), name.size());
            self._arena_tok(clang::tok::identifier, SourceRange::from_bounds(loc, len), ns);
            self._tokens.get(self._tokens.size() - 1)->setIdentifierInfo(self._pp->getIdentifierInfo(name));
            return true;
        }
        var t = self._tokens.slot();
        t->startToken();
        t->setKind(clang::tok::identifier);
        t->setIdentifierInfo(self._pp->getIdentifierInfo(name));
        t->setLocation(self._loc(at));
        t->setLength(self._rest(loc, at, len));
        return true;
    }

    priv fn _intern(self, s: ref!(nstring)) -> u32 {
        ICE_IF(self._sealed, "TokenSink: intern after arena registration");
        var key = libcxx::string(s.raw_string());
        var it = self._dedup.find(key);
        if it != self._dedup.end() { return it->second; }
        var off = static_cast::<u32>(self._arena_text.size());
        self._arena_text.append(key);
        // A separator no pp-number can continue through. NumericLiteralParser
        // reads ONE byte past the token (Sema::ActOnNumericConstant: "wants to
        // overread by one character") and trusts it to end the number; packed
        // back to back, `256` followed by `512` would fail to lex. Offsets and
        // lengths are unaffected: the byte is never part of a token.
        self._arena_text.push_back('\n');
        self._dedup.insert(libcxx::make_pair(key, off));
        return off;
    }

    priv fn _arena_tok(self, k: clang::tok::TokenKind, r: SourceRange, spelling: ref!(nstring)) -> bool {
        var alen = static_cast::<u32>(spelling.size());
        var aoff = self._intern(spelling);

        var t = self._tokens.slot();
        t->startToken();
        t->setKind(k);
        t->setLength(alen);

        var p = self._pending.slot();
        p->tok_index = self._tokens.size() - 1;
        p->arena_off = aoff;
        p->arena_len = alen;
        p->kro_start = r.start;
        p->kro_len   = r.size();
        return true;
    }

    /// # Lifecycle

    fn has_arena(self) -> bool { return self._arena_text.size() > 0; }

    fn seal_arena(self) -> llvm::StringRef {
        self._sealed = true;
        return llvm::StringRef(self._arena_text.data(), self._arena_text.size());
    }

    /// Spelling loc in the arena, expansion range on the original Kairo bytes.
    fn patch_pending(self, afid: clang::FileID) {
        ICE_IF((!self._sealed) && (!self._pending.empty()), "TokenSink: patch_pending before seal_arena");
        for var i: usize = 0; i < self._pending.size(); ++i {
            var p = self._pending.get(i);
            var spelling = self._csm->getComposedLoc(afid, p->arena_off);
            var end = p->kro_start;
            if p->kro_len > 1 { end = end.advance(static_cast::<usize>(p->kro_len - 1)); }
            var loc = self._csm->createExpansionLoc(
                spelling, self._loc(p->kro_start), self._loc(end),
                static_cast::<usize>(p->arena_len), true);
            var t = self._tokens.get(p->tok_index);
            t->setLocation(loc);
            t->setLength(p->arena_len);
        }
    }

    /// Copy into a clang-owned array and enter it. The copy is REQUIRED:
    /// EnterTokenStream takes ownership and deletes the array.
    fn drain_into_pp(self) {
        ICE_IF((!self._pending.empty()) && (!self._sealed), "TokenSink: drain with unpatched pending tokens");
        var n = self._tokens.size();
        ICE_IF(n <= 0, "TokenSink: drain on empty stream");
        var arr = libcxx::make_unique::<std::Legacy::array::<clang::Token>>(n);
        for (var i: usize = 0; i < n; ++i) { arr[i] = *(self._tokens.get(i)); }
        self._pp->EnterTokenStream(libcxx::move(arr), n, true, true);
    }

    /// # Introspection (TokenStreamPrinter)

    fn token_count(self) -> usize { return self._tokens.size(); }
    fn get_token(self, i: usize) -> *clang::Token { return self._tokens.get(i); }
    fn pending_count(self) -> usize { return self._pending.size(); }
    fn get_pending(self, i: usize) -> *PendingArenaTok { return self._pending.get(i); }

    fn is_divergent(self, tok_index: usize) -> bool {
        for var i: usize = 0; i < self._pending.size(); ++i {
            if self._pending.get(i)->tok_index == tok_index { return true; }
        }
        return false;
    }

    fn divergent_spelling(self, tok_index: usize) -> string {
        for var i: usize = 0; i < self._pending.size(); ++i {
            var p = self._pending.get(i);
            if p->tok_index != tok_index { continue; }
            return string(self._arena_text.data() + static_cast::<usize>(p->arena_off),
                          static_cast::<usize>(p->arena_len));
        }
        return "";
    }

    /// Kairo byte offset of token \p i in whichever fid it blames, or
    /// u32(-1) if it blames none (scratch, predefines). The printer's fid
    /// column says which file; filtering to the home file here hid every
    /// preamble token's offset behind a `?`.
    fn kairo_offset(self, i: usize) -> u32 {
        var t   = self._tokens.get(i);
        var loc = t->getLocation();
        if loc.isInvalid() { return u32(-1); }
        var dec = self._csm->getDecomposedExpansionLoc(loc);
        if self._locmap->kairo_fid(dec.first) == static_cast::<FileID>(u32(-1)) { return u32(-1); }
        return static_cast::<u32>(dec.second);
    }

    /// The Kairo fid token \p i blames, or u32(-1).
    fn kairo_fid(self, i: usize) -> u32 {
        var t   = self._tokens.get(i);
        var loc = t->getLocation();
        if loc.isInvalid() { return u32(-1); }
        var dec = self._csm->getDecomposedExpansionLoc(loc);
        return static_cast::<u32>(self._locmap->kairo_fid(dec.first));
    }
}