/// --- The Kairo Project ------------------------------ Analyzer/Json.k --- ///
///
///   JSON for the language server: a flat parsed document and a text writer.
///
///   Two halves, deliberately not one tree type:
///
///     JsonDoc     what arrives (a request, kairo_compile.json, an index the
///                 worker wrote). Parsed once into ONE node array; a value is
///                 an index into it. Nothing is copied to read a field.
///     JsonWriter  what leaves. Appends text; there is no tree to build first.
///
///   WHY NOT A RECURSIVE VALUE CLASS: `class Json { var items: [Json] }` does
///   not compile: the vector's copy constraint is checked while
///   the element type is still incomplete, so the class loses its copy
///   constructor. The flat form is also what an LSP wants: a 2 MB index is
///   one allocation per string, not one per value.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "kals_num.h"

pub enum JsonKind derives u8 {
    Null,
    Bool,
    Number,
    String,
    Array,
    Object,
}

/// "No node": what every lookup returns for a missing key or a wrong kind.
/// Every accessor accepts it and answers with the empty value, so a chain of
/// lookups (`d.get(d.get(root, "a"), "b")`) needs no check until the end.
pub fn json_none() -> u32 {
    return u32::MAX
}

/// One value. Children of an array or object are a linked list through
/// `next`; an object member carries its key in `key`.
pub struct JsonNode {
    var kind:  JsonKind = JsonKind::Null
    var flag:  bool     = false          ///< Bool: the value. Number: true when integral.
    var num:   f64      = 0.0
    var ival:  i64      = 0
    var text:  string   = ""             ///< String: the decoded value.
    var key:   string   = ""             ///< set when this node is an object member
    var first: u32      = u32::MAX       ///< first child (Array, Object)
    var next:  u32      = u32::MAX       ///< next sibling
    var count: u32      = 0              ///< number of children
}

extend JsonNode {
    pub fn copy(const self) -> JsonNode {
        return JsonNode {
            kind:  self.kind,
            flag:  self.flag,
            num:   self.num,
            ival:  self.ival,
            text:  self.text.copy(),
            key:   self.key.copy(),
            first: self.first,
            next:  self.next,
            count: self.count,
        }
    }
}

pub class JsonDoc {
    pub var nodes: [JsonNode]
    pub var root:  u32        = u32::MAX
    pub var error: string     = ""       ///< empty when the parse succeeded

    priv var src_: string = ""
    priv var pos_: usize  = 0

    fn JsonDoc(self) = default

    pub fn copy(const self) -> JsonDoc {
        var o = JsonDoc()
        o.nodes = self.nodes.copy()
        o.root  = self.root
        o.error = self.error.copy()
        o.src_  = self.src_.copy()
        o.pos_  = self.pos_
        return o
    }

    /// Parses `text`. On failure `error` says why and `root` is JSON_NONE.
    fn parse(self, const text: string) -> bool {
        self.nodes.clear()
        self.error = ""
        self.src_  = text.copy()
        self.pos_  = 0
        self.root  = self.value_(0)
        if self.error.is_empty() {
            self.ws_()
            if self.pos_ < self.src_.size() {
                self.fail_("trailing characters after the value")
            }
        }

        if !self.error.is_empty() {
            self.root = json_none()
            return false
        }

        return true
    }

    // --- reading ---------------------------------------------------------

    fn kind(const self, n: u32) -> JsonKind {
        if n == json_none() {
            return JsonKind::Null
        }

        return self.nodes[n as usize].kind
    }

    fn is_number(const self, n: u32) -> bool {
        return self.kind(n) == JsonKind::Number
    }

    fn is_object(const self, n: u32) -> bool {
        return self.kind(n) == JsonKind::Object
    }

    /// Member `key` of object `n`, or JSON_NONE.
    fn get(const self, n: u32, const key: string) -> u32 {
        if self.kind(n) != JsonKind::Object {
            return json_none()
        }

        var c = self.nodes[n as usize].first
        while c != json_none() {
            if self.nodes[c as usize].key == key {
                return c
            }

            c = self.nodes[c as usize].next
        }

        return json_none()
    }

    /// First child of an array or object; walk on with next().
    fn first(const self, n: u32) -> u32 {
        if n == json_none() {
            return json_none()
        }

        return self.nodes[n as usize].first
    }

    fn next(const self, n: u32) -> u32 {
        if n == json_none() {
            return json_none()
        }

        return self.nodes[n as usize].next
    }

    fn count(const self, n: u32) -> usize {
        if n == json_none() {
            return 0
        }

        return self.nodes[n as usize].count as usize
    }

    /// The key of an object member (empty for anything else).
    fn key(const self, n: u32) -> string {
        if n == json_none() {
            return ""
        }

        return self.nodes[n as usize].key.copy()
    }

    fn str(const self, n: u32) -> string {
        if self.kind(n) != JsonKind::String {
            return ""
        }

        return self.nodes[n as usize].text.copy()
    }

    fn as_int(const self, n: u32) -> i64 {
        if self.kind(n) != JsonKind::Number {
            return 0
        }

        return self.nodes[n as usize].ival
    }

    fn num(const self, n: u32) -> f64 {
        if self.kind(n) != JsonKind::Number {
            return 0.0
        }

        return self.nodes[n as usize].num
    }

    fn boolean(const self, n: u32) -> bool {
        if self.kind(n) != JsonKind::Bool {
            return false
        }

        return self.nodes[n as usize].flag
    }

    fn get_str(const self, n: u32, const key: string) -> string {
        return self.str(self.get(n, key))
    }

    fn get_int(const self, n: u32, const key: string) -> i64 {
        return self.as_int(self.get(n, key))
    }

    fn get_bool(const self, n: u32, const key: string) -> bool {
        return self.boolean(self.get(n, key))
    }

    /// Re-serializes the value at `n`. A request id is echoed with this: it
    /// may be a number or a string and has to go back as the kind it came.
    fn dump(const self, n: u32) -> string {
        var w = JsonWriter()
        self.dump_(n, &w)
        return w.out.copy()
    }

    priv fn dump_(const self, n: u32, w: *JsonWriter) {
        var k = self.kind(n)
        if k == JsonKind::Null {
            w->nul()
            return
        }

        if k == JsonKind::Bool {
            w->boolean(self.nodes[n as usize].flag)
            return
        }

        if k == JsonKind::Number {
            if self.nodes[n as usize].flag {
                w->integer(self.nodes[n as usize].ival)
            } else {
                w->num(self.nodes[n as usize].num)
            }

            return
        }

        if k == JsonKind::String {
            w->str(self.nodes[n as usize].text)
            return
        }

        if k == JsonKind::Array {
            w->begin_array()
            var c = self.nodes[n as usize].first
            while c != json_none() {
                self.dump_(c, w)
                c = self.nodes[c as usize].next
            }

            w->end_array()
            return
        }

        w->begin_object()
        var c = self.nodes[n as usize].first
        while c != json_none() {
            w->key(self.nodes[c as usize].key)
            self.dump_(c, w)
            c = self.nodes[c as usize].next
        }

        w->end_object()
    }

    // --- parsing ---------------------------------------------------------

    priv fn fail_(self, const why: string) {
        // The FIRST failure is the cause; everything after it is the parser
        // unwinding through input it cannot parse.
        if self.error.is_empty() {
            self.error = f"JSON: {why} at byte {self.pos_}"
        }
    }

    priv fn ws_(self) {
        while self.pos_ < self.src_.size() {
            var c = self.src_.data()[self.pos_]
            if (c != (' ' as u8))
                && (c != ('\t' as u8))
                && (c != ('\n' as u8))
                && (c != ('\r' as u8)) {
                return
            }

            self.pos_ += 1
        }
    }

    priv fn new_(self, kind: JsonKind) -> u32 {
        var n = JsonNode{}
        n.kind = kind
        self.nodes.push(n)
        return (self.nodes.size() - 1) as u32
    }

    priv fn literal_(self, const word: string) -> bool {
        if (self.pos_ + word.size()) > self.src_.size() {
            return false
        }

        for var i: usize = 0; i < word.size(); ++i {
            if self.src_.data()[self.pos_ + i] != word.data()[i] {
                return false
            }
        }

        self.pos_ += word.size()
        return true
    }

    priv fn value_(self, depth: u32) -> u32 {
        // A request is client input: bound the recursion so a hostile or
        // broken `[[[[...` cannot run the server out of stack.
        if depth > 256 {
            self.fail_("nesting too deep")
            return json_none()
        }

        self.ws_()
        if self.pos_ >= self.src_.size() {
            self.fail_("unexpected end of input")
            return json_none()
        }

        var c = self.src_.data()[self.pos_]
        if c == ('{' as u8) {
            return self.object_(depth)
        }

        if c == ('[' as u8) {
            return self.array_(depth)
        }

        if c == ('"' as u8) {
            var n = self.new_(JsonKind::String)
            var s = self.string_()
            self.nodes[n as usize].text = s.copy()
            return n
        }

        if c == ('t' as u8) {
            if !self.literal_("true") {
                self.fail_("invalid literal")
                return json_none()
            }

            var n = self.new_(JsonKind::Bool)
            self.nodes[n as usize].flag = true
            return n
        }

        if c == ('f' as u8) {
            if !self.literal_("false") {
                self.fail_("invalid literal")
                return json_none()
            }

            return self.new_(JsonKind::Bool)
        }

        if c == ('n' as u8) {
            if !self.literal_("null") {
                self.fail_("invalid literal")
                return json_none()
            }

            return self.new_(JsonKind::Null)
        }

        if (c == ('-' as u8)) || ((c >= ('0' as u8)) && (c <= ('9' as u8))) {
            return self.number_()
        }

        self.fail_("unexpected character")
        return json_none()
    }

    priv fn object_(self, depth: u32) -> u32 {
        var obj = self.new_(JsonKind::Object)
        self.pos_ += 1
        var last = json_none()

        self.ws_()
        if (self.pos_ < self.src_.size()) && (self.src_.data()[self.pos_] == ('}' as u8)) {
            self.pos_ += 1
            return obj
        }

        while self.error.is_empty() {
            self.ws_()
            if (self.pos_ >= self.src_.size()) || (self.src_.data()[self.pos_] != ('"' as u8)) {
                self.fail_("expected a member name")
                break
            }

            var k = self.string_()
            self.ws_()
            if (self.pos_ >= self.src_.size()) || (self.src_.data()[self.pos_] != (':' as u8)) {
                self.fail_("expected ':'")
                break
            }

            self.pos_ += 1
            var v = self.value_(depth + 1)
            if v == json_none() {
                break
            }

            self.nodes[v as usize].key = k.copy()
            if last == json_none() {
                self.nodes[obj as usize].first = v
            } else {
                self.nodes[last as usize].next = v
            }

            last = v
            self.nodes[obj as usize].count += 1

            self.ws_()
            if self.pos_ >= self.src_.size() {
                self.fail_("unterminated object")
                break
            }

            var c = self.src_.data()[self.pos_]
            self.pos_ += 1
            if c == ('}' as u8) {
                break
            }

            if c != (',' as u8) {
                self.fail_("expected ',' or '}'")
                break
            }
        }

        return obj
    }

    priv fn array_(self, depth: u32) -> u32 {
        var arr = self.new_(JsonKind::Array)
        self.pos_ += 1
        var last = json_none()

        self.ws_()
        if (self.pos_ < self.src_.size()) && (self.src_.data()[self.pos_] == (']' as u8)) {
            self.pos_ += 1
            return arr
        }

        while self.error.is_empty() {
            var v = self.value_(depth + 1)
            if v == json_none() {
                break
            }

            if last == json_none() {
                self.nodes[arr as usize].first = v
            } else {
                self.nodes[last as usize].next = v
            }

            last = v
            self.nodes[arr as usize].count += 1

            self.ws_()
            if self.pos_ >= self.src_.size() {
                self.fail_("unterminated array")
                break
            }

            var c = self.src_.data()[self.pos_]
            self.pos_ += 1
            if c == (']' as u8) {
                break
            }

            if c != (',' as u8) {
                self.fail_("expected ',' or ']'")
                break
            }
        }

        return arr
    }

    priv fn hex4_(self) -> u32 {
        var v: u32 = 0
        for var i: usize = 0; i < 4; ++i {
            if self.pos_ >= self.src_.size() {
                self.fail_("truncated \\u escape")
                return 0
            }

            var c = self.src_.data()[self.pos_] as u32
            self.pos_ += 1
            var d: u32 = 0
            if (c >= ('0' as u8)) && (c <= ('9' as u8)) {
                d = c - 48
            } else if (c >= ('a' as u8)) && (c <= ('f' as u8)) {
                d = c - 87
            } else if (c >= ('A' as u8)) && (c <= ('F' as u8)) {
                d = c - 55
            } else {
                self.fail_("invalid \\u escape")
                return 0
            }

            v = (v << 4) | d
        }

        return v
    }

    /// The length of the well-formed UTF-8 sequence that starts at `at`
    /// (RFC 3629: no overlong form, no surrogate, nothing above U+10FFFF), or
    /// 0 when the bytes there are not one.
    priv fn utf8_len_(const self, at: usize) -> usize {
        var n  = self.src_.size()
        var c0 = self.src_.data()[at]
        if c0 < 0x80 {
            return 1
        }

        var need: usize = 0
        var lo:   u8    = 0x80
        var hi:   u8    = 0xBF
        if (c0 >= 0xC2) && (c0 <= 0xDF) {
            need = 1
        } else if c0 == 0xE0 {
            need = 2
            lo   = 0xA0
        } else if c0 == 0xED {
            need = 2
            hi   = 0x9F
        } else if (c0 >= 0xE1) && (c0 <= 0xEF) {
            need = 2
        } else if c0 == 0xF0 {
            need = 3
            lo   = 0x90
        } else if c0 == 0xF4 {
            need = 3
            hi   = 0x8F
        } else if (c0 >= 0xF1) && (c0 <= 0xF3) {
            need = 3
        } else {
            return 0
        }

        if (at + need) >= n {
            return 0
        }

        var c1 = self.src_.data()[at + 1]
        if (c1 < lo) || (c1 > hi) {
            return 0
        }

        for var i: usize = 2; i <= need; ++i {
            var c = self.src_.data()[at + i]
            if (c < 0x80) || (c > 0xBF) {
                return 0
            }
        }

        return need + 1
    }

    /// Reads a string token; `pos_` is at the opening quote.
    priv fn string_(self) -> string {
        var out = string()
        self.pos_ += 1
        // `run` is the first source byte not yet copied; every cut falls on an
        // ASCII byte (a quote or a backslash), so a run never ends inside a
        // multibyte character.
        var run = self.pos_
        while self.pos_ < self.src_.size() {
            var c = self.src_.data()[self.pos_]
            if c == ('"' as u8) {
                out += self.src_[run..self.pos_]
                self.pos_ += 1
                return out
            }

            if c < 0x20 {
                self.fail_("unescaped control character in a string")
                return out
            }

            if c >= 0x80 {
                var len = self.utf8_len_(self.pos_)
                if len == 0 {
                    self.fail_("invalid UTF-8 in a string")
                    return out
                }

                self.pos_ += len
                continue
            }

            self.pos_ += 1
            if c != ('\\' as u8) {
                continue
            }

            out += self.src_[run..(self.pos_ - 1)]
            if self.pos_ >= self.src_.size() {
                break
            }

            var e = self.src_.data()[self.pos_]
            self.pos_ += 1
            if e == ('n' as u8) {
                out.push('\n')
            } else if e == ('t' as u8) {
                out.push('\t')
            } else if e == ('r' as u8) {
                out.push('\r')
            } else if e == ('b' as u8) {
                out.push('\b')
            } else if e == ('f' as u8) {
                out.push('\f')
            } else if e == ('u' as u8) {
                var cp = self.hex4_()
                if !self.error.is_empty() {
                    return out
                }

                // A high surrogate is half a character: its low half follows
                // as a second \u escape, and the pair is ONE code point. A
                // high surrogate followed by anything else that is a \u
                // escape has no partner.
                if (cp >= 0xD800)
                    && (cp <= 0xDBFF)
                    && ((self.pos_ + 1) < self.src_.size())
                    && (self.src_.data()[self.pos_] == ('\\' as u8))
                    && (self.src_.data()[self.pos_ + 1] == ('u' as u8)) {
                    self.pos_ += 2
                    var lo = self.hex4_()
                    if !self.error.is_empty() {
                        return out
                    }

                    if (lo < 0xDC00) || (lo > 0xDFFF) {
                        self.fail_(
                            "high surrogate not followed by a low surrogate",
                        )

                        return out
                    }

                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
                }

                utf8_append(&out, cp)
            } else if (e == ('"' as u8)) || (e == ('\\' as u8)) || (e == ('/' as u8)) {
                // The escaped character is itself, so it joins the next run.
                run = self.pos_ - 1
                continue
            } else {
                self.pos_ -= 1
                self.fail_("invalid escape")
                return out
            }

            run = self.pos_
        }

        self.fail_("unterminated string")
        return out
    }

    priv fn digits_(self) -> usize {
        var start = self.pos_
        while (self.pos_ < self.src_.size())
            && (self.src_.data()[self.pos_] >= ('0' as u8))
            && (self.src_.data()[self.pos_] <= ('9' as u8)) {
            self.pos_ += 1
        }

        return self.pos_ - start
    }

    /// Reads a number per RFC 8259 section 6:
    /// `-? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE] [+-]? [0-9]+)?`. The double is
    /// the correctly rounded value of the token. An integer token that fits i64
    /// keeps its exact value; a larger one is a non-integral number whose
    /// integer view saturates.
    priv fn number_(self) -> u32 {
        var n     = self.new_(JsonKind::Number)
        var start = self.pos_
        var neg   = false
        var whole = true

        if self.src_.data()[self.pos_] == ('-' as u8) {
            neg = true
            self.pos_ += 1
        }

        var int_start = self.pos_
        if self.digits_() == 0 {
            self.fail_("expected a digit in a number")
            return n
        }

        if (self.pos_ - int_start) > 1 && self.src_.data()[int_start] == ('0' as u8) {
            self.fail_("leading zero in a number")
            return n
        }

        var int_end = self.pos_
        if (self.pos_ < self.src_.size()) && (self.src_.data()[self.pos_] == ('.' as u8)) {
            whole = false
            self.pos_ += 1
            if self.digits_() == 0 {
                self.fail_("expected a digit after '.'")
                return n
            }
        }

        var mant_end     = self.pos_
        var ex:      u64 = 0
        var ex_neg       = false
        var has_exp      = false
        if (self.pos_ < self.src_.size())
            && ((self.src_.data()[self.pos_] == ('e' as u8))
                || (self.src_.data()[self.pos_] == ('E' as u8))) {
            whole   = false
            has_exp = true
            self.pos_ += 1
            if (self.pos_ < self.src_.size())
                && ((self.src_.data()[self.pos_] == ('-' as u8))
                    || (self.src_.data()[self.pos_] == ('+' as u8))) {
                ex_neg = self.src_.data()[self.pos_] == ('-' as u8)
                self.pos_ += 1
            }

            var ex_start = self.pos_
            if self.digits_() == 0 {
                self.fail_("expected a digit in the exponent")
                return n
            }

            // The accumulator stops growing past 2^40, far above any clamp;
            // it is u64 so that bound fits on 32-bit targets too.
            for var i: usize = ex_start; i < self.pos_; ++i {
                if ex < 0x10000000000 {
                    ex = (ex * 10) + ((self.src_.data()[i] - 48) as u64)
                }
            }
        }

        var len      = self.pos_ - start
        var num: f64 = 0.0
        if has_exp && (ex > ((len + 400) as u64)) {
            // Past the token's own length plus the double's range the result
            // is infinity or zero whatever the exponent is, so a smaller
            // exponent of the same sign gives the same double without the
            // converter's cost growing with the digits.
            var tok = string()
            tok += self.src_[start..mant_end]
            tok += if ex_neg => "e-" else => "e"
            tok += f"{len + 400}"
            num = unsafe kals_parse_f64(unsafe &tok.data()[0], tok.size())
        } else {
            num = unsafe kals_parse_f64(unsafe &self.src_.data()[start], len)
        }

        var ival: i64 = 0
        if whole {
            // Magnitude with overflow detection: i64 min is 2^63.
            var mag: u64 = 0
            var over     = false
            for var i: usize = int_start; i < int_end; ++i {
                var d = (self.src_.data()[i] - 48) as u64
                if mag > ((0xFFFFFFFFFFFFFFFF - d) / 10) {
                    over = true
                    break
                }

                mag = (mag * 10) + d
            }

            if !over && (!neg && (mag <= 0x7FFFFFFFFFFFFFFF)) {
                ival = mag as i64
            } else if !over && neg && (mag <= 0x8000000000000000) {
                ival = (0 - (mag - 1) as i64) - 1
            } else {
                whole = false
                ival  = if neg => (0 - 9223372036854775807) - 1 else => 9223372036854775807
            }
        } else if num != num {
            ival = 0
        } else if num >= 9223372036854775807.0 {
            ival = 9223372036854775807
        } else if num <= (0.0 - 9223372036854775807.0) {
            ival = (0 - 9223372036854775807) - 1
        } else {
            ival = num as i64
        }

        self.nodes[n as usize].flag = whole
        self.nodes[n as usize].num  = num
        self.nodes[n as usize].ival = ival
        return n
    }
}

/// Appends code point `cp` to `out` as UTF-8. A lone surrogate (a `\ud800`
/// escape with no partner) is kept as its three-byte form, which is not valid
/// UTF-8, so those bytes go in as one run.
pub fn utf8_append(out: *string, cp: u32) {
    if (cp >= 0xD800) && (cp <= 0xDFFF) {
        var raw: [u8]
        raw.push((0xE0 | (cp >> 12)) as u8)
        raw.push((0x80 | ((cp >> 6) & 0x3F)) as u8)
        raw.push((0x80 | (cp & 0x3F)) as u8)
        out->push_string(
            string::from_bytes_unchecked(const &raw[0], raw.size()),
        )
    } else {
        out->push(cp)
    }
}

/// appends JSON text; commas are placed by the writer.
///
/// Usage is strictly nested: begin_object, then key + one value per
/// member, end_object. `raw()` splices text that is already JSON (a
/// request id being echoed, a fragment the worker pre-rendered).
pub class JsonWriter {
    pub var out: string = ""

    /// One entry per open container: true once it holds a value, which is
    /// what decides whether the next value needs a comma in front.
    priv var has_: [bool]

    /// A key was just written, so the value that follows takes no comma.
    priv var after_key_: bool = false

    fn JsonWriter(self) = default

    priv fn sep_(self) {
        if self.after_key_ {
            self.after_key_ = false
            return
        }

        if self.has_.is_empty() {
            return
        }

        var top = self.has_.size() - 1
        if self.has_[top] {
            self.out.push(',')
        }

        self.has_[top] = true
    }

    fn begin_object(self) {
        self.sep_()
        self.out.push('{')
        self.has_.push(false)
    }

    fn end_object(self) {
        self.out.push('}')
        self.has_.pop()
    }

    fn begin_array(self) {
        self.sep_()
        self.out.push('[')
        self.has_.push(false)
    }

    fn end_array(self) {
        self.out.push(']')
        self.has_.pop()
    }

    fn key(self, const k: string) {
        self.sep_()
        self.quote_(k)
        self.out.push(':')
        self.after_key_ = true
    }

    fn str(self, const s: string) {
        self.sep_()
        self.quote_(s)
    }

    fn integer(self, v: i64) {
        self.sep_()
        self.out += f"{v}"
    }

    fn uint(self, v: usize) {
        self.sep_()
        self.out += f"{v}"
    }

    /// JSON has no spelling for an infinity or a NaN: they are written as
    /// `null`.
    fn num(self, v: f64) {
        self.sep_()
        if (v - v) != 0.0 {
            self.out += "null"
            return
        }

        self.out += f"{v}"
    }

    fn boolean(self, v: bool) {
        self.sep_()
        if v {
            self.out += "true"
        } else {
            self.out += "false"
        }
    }

    fn nul(self) {
        self.sep_()
        self.out += "null"
    }

    /// Splices `json`, which must already be one complete JSON value.
    fn raw(self, const json: string) {
        self.sep_()
        self.out += json
    }

    // key + value in one call: the shape nearly every member has.

    fn field(self, const k: string, const v: string) {
        self.key(k)
        self.str(v)
    }

    fn field_int(self, const k: string, v: i64) {
        self.key(k)
        self.integer(v)
    }

    fn field_uint(self, const k: string, v: usize) {
        self.key(k)
        self.uint(v)
    }

    fn field_bool(self, const k: string, v: bool) {
        self.key(k)
        self.boolean(v)
    }

    fn field_raw(self, const k: string, const json: string) {
        self.key(k)
        self.raw(json)
    }

    priv fn quote_(self, const s: string) {
        var hex = "0123456789abcdef"
        self.out.push('"')
        // `run` is the first byte not yet copied; every cut falls on an ASCII
        // byte, so a run never ends inside a multibyte character.
        var run: usize = 0
        for var i: usize = 0; i < s.size(); ++i {
            var c   = s.data()[i]
            var esc = ""
            if c == ('"' as u8) {
                esc = "\\\""
            } else if c == ('\\' as u8) {
                esc = "\\\\"
            } else if c == ('\n' as u8) {
                esc = "\\n"
            } else if c == ('\r' as u8) {
                esc = "\\r"
            } else if c == ('\t' as u8) {
                esc = "\\t"
            } else if c < (' ' as u8) {
                // Every other control character must be escaped; bytes >= 0x80
                // are UTF-8 and pass through untouched.
                esc = "\\u00"
                esc.push(hex.data()[(c >> 4) as usize])
                esc.push(hex.data()[(c & 15) as usize])
            } else {
                continue
            }

            self.out += s[run..i]
            self.out += esc
            run = i + 1
        }

        self.out += s[run..]
        self.out.push('"')
    }
}
