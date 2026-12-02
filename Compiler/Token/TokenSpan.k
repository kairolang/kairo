/// --- The Kairo Project ---------------------------- Token/TokenSpan.k --- ///
///
///   TokenSpan: a read-only window over a range of a TokenBuffer.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// read-only span over a TokenBuffer only allows lexed tokens to be span'ed not string parsed tokens since they are 64-bound buffers
import Token::Token::Token
import Token::TokenBuffer::TokenBuffer

pub class TokenSpan {
    priv var _buffer: *TokenBuffer<512>?
    priv var _flat:   unsafe *Token      = &null // Supports flattened tokens for f-string exprs
    priv var _start:  usize
    priv var _length: usize
    priv var _eof:    Token              = Token::eof() // what get() hands out past the window's last token

    fn TokenSpan(self) {
        self._buffer = &null
        self._flat   = &null
        self._start  = 0
        self._length = 0
        self._eof    = Token::eof()
    }

    /// Standard constructor for the main Lexer buffer
    pub fn TokenSpan(self, buffer: *TokenBuffer<512>?, start: usize, length: usize) {
        self._buffer = buffer
        self._flat   = &null
        self._start  = start
        self._length = length
        self._refresh_eof()
    }

    pub fn TokenSpan(self, buff: *TokenBuffer<512>) {
        self._buffer = buff
        self._flat   = &null
        self._start  = 0
        self._length = buff->size()
        self._refresh_eof()
    }

    /// Used for f-string exprs
    fn TokenSpan(self, flat_array: unsafe *Token, length: usize) {
        self._buffer = &null
        self._flat   = flat_array
        self._start  = 0
        self._length = length
        self._refresh_eof()
    }

    /// the end-of-input token sits one byte past the window's last token.
    priv fn _refresh_eof(self) {
        self._eof = if (self._length == 0) => (Token::eof())
                    else => Token::eof_after(*self.get(self._length - 1))
    }

    /// what get() hands out at or past size(): never null, so a cursor that
    /// walks off the window reads an end-of-input token.
    pub fn eof(self) -> *Token {
        return &self._eof
    }

    pub fn size(self) -> usize {
        return self._length
    }

    pub fn get(self, index: usize) -> *Token {
        if index >= self._length {
            return self.eof()
        }

        // If we have a standard 512 buffer, use chunked indexing
        if self._buffer != &null {
            return self._buffer->get(self._start + index)
        }

        // Otherwise, use flat array indexing
        return &self._flat[self._start + index]
    }

    fn op [] (self, index: usize) -> Token {
        return *self.get(index)
    }
}
