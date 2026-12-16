/// --- The Kairo Project ------------------------------ Native/Shims.k --- ///
///
///   The build-wide counters, the exact-bytes file write, the float literal
///   reader, the f8 literal encoder and the tool's version: the parts of the
///   Native shims that are ordinary code. Native/Shims.hh keeps the
///   spellings Kairo has no syntax for (macros, `volatile`, `struct stat`,
///   the weakly linked heap census).
///
///   The counters are function-local statics of inline functions: one
///   instance program-wide however many modules inline them.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Shims.hh" // version_string
ffi "c++" import "Native/Types.hh" // Atomic
ffi "c++" import "llvm/ADT/APFloat.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "system_error"

import std::c_char

/// Uses of a header set's clang AST after it was released early
/// (HeaderSet::_note_late). Expected 0; the driver reports a nonzero count.
pub inline fn header_set_late_uses() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

/// -finfer-purity's totals over the build (FnPurityCheck::settle, one add per
/// TU, from the Sema pool); --print-stats reports them.
pub inline fn purity_inferred_const() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

pub inline fn purity_inferred_pure() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

/// Inferred levels the termination proof took away (FnPurityCheck::settle):
/// for a loop in the function's own body, and for a call (a callee not
/// proven, or a call cycle).
pub inline fn purity_unproven_loop() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

pub inline fn purity_unproven_call() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

/// Inferred levels that stand without the attribute, as the function can
/// crash (FnPurityCheck::settle).
pub inline fn purity_can_crash() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

/// Header sets re-parsed after HeaderSet::release_unused.
pub inline fn header_set_revivals() -> *kairo::std::Atomic<u64> {
    static n: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    return &n
}

/// `text` written to `path` byte for byte: no newline translation on any
/// host. llvm::sys::writeFileWithEncoding writes in text mode, so on Windows
/// every '\n' becomes "\r\n" while LinkFS::read hands bytes back as they are;
/// the Kairo library's manifest reads back paths ending in '\r'. The error
/// code of the failed open or write, or none.
pub fn write_file_exact(path: llvm::StringRef, text: llvm::StringRef) -> cxx::std::error_code {
    var ec = cxx::std::error_code()
    var os = llvm::raw_fd_ostream(path, &ec, llvm::sys::fs::OF_None)
    if ec.value() != 0 {
        return ec
    }

    os.write(text.data(), text.size())
    os.close()
    // The stream's destructor ends the process when the error flag is still
    // set, so the flag is read and cleared here: a failed write is the
    // caller's to report.
    ec = os.error()
    os.clear_error()
    return ec
}

/// The f8e4m3 (`e5m2` false: OCP E4M3FN) or f8e5m2 encoding of a float
/// literal's digits `s[0..n)` (decimal, or `0x` hex with its `p`
/// exponent; no separators, no suffix), rounded ONCE to nearest even, as
/// clang rounds a literal at its own type: EmitIR emits an f8 literal as
/// its class's `from_bits(<this>)` since no C++ literal has the
/// format and a double literal would round twice. E4M3FN has no infinity:
/// an overflow saturates to +/-448, Kairo's rule (num/Float8.k), where
/// APFloat would give NaN. -1 when APFloat does not read the digits.
pub fn f8_literal_bits(s: unsafe *const u8, n: usize, e5m2: bool) -> i32 {
    var v = llvm::APFloat(
        if e5m2 => llvm::APFloat::Float8E5M2() else => llvm::APFloat::Float8E4M3FN(),
    )

    var st = read_float_text(
        &v,
        llvm::StringRef(unsafe (s as unsafe *const c_char), n),
    )

    if st < 0 {
        return -1
    }

    if !e5m2 && ((st as u32) & (llvm::APFloat::opOverflow as u32)) != 0 {
        return if v.isNegative() => 0xFE else => 0x7E
    }

    return v.bitcastToAPInt().getZExtValue() as i32
}

/// The bf16 encoding of a float literal's digits `s[0..n)` (as
/// f8_literal_bits takes them), rounded once to nearest even. -1 when APFloat
/// does not read the digits.
pub fn bf16_literal_bits(s: unsafe *const u8, n: usize) -> i32 {
    var v = llvm::APFloat(llvm::APFloat::BFloat())
    var st = read_float_text(
        &v,
        llvm::StringRef(unsafe (s as unsafe *const c_char), n),
    )

    if st < 0 {
        return -1
    }

    return v.bitcastToAPInt().getZExtValue() as i32
}

/// Whether a float literal's digits `s[0..n)` (as f8_literal_bits takes
/// them) are exact in f32: APFloat reads them without rounding. false when
/// APFloat does not read the digits.
pub fn f32_literal_exact(s: unsafe *const u8, n: usize) -> bool {
    var v = llvm::APFloat(llvm::APFloat::IEEEsingle())
    var st = read_float_text(
        &v,
        llvm::StringRef(unsafe (s as unsafe *const c_char), n),
    )

    return st >= 0 && ((st as u32) & (llvm::APFloat::opInexact as u32)) == 0
}

/// Reads the number text `text` (FloatData::number_text's form: no
/// separators, no suffix) into `v` at its format, rounded once to nearest
/// even. APFloat's opStatus bits (opOverflow: the value rounded to an
/// infinity, or saturated where the format has none), or -1 when APFloat
/// does not read the text.
pub fn read_float_text(v: *llvm::APFloat, text: llvm::StringRef) -> i32 {
    var st = v->convertFromString(text, llvm::RoundingMode::NearestTiesToEven)

    if !(st as bool) {
        llvm::consumeError(st.takeError())
        return -1
    }

    return (st.get() as u32) as i32
}

/// This tool's version as --version prints it (`kairo-0.3.2`,
/// `kairo-0.3.2+dev.<date>`, or `unknown` for a build that defines none).
/// version_string() is a C `const char *`: an f-string would format the
/// pointer, so the text is copied into a string.
pub fn kairo_version() -> string {
    return string(
        unsafe ((kairo::version_string() as unsafe *const u8) as *const u8),
    )
}

/// The id the build that made this tool gave it (build_id_string), the
/// same in every tool of that build; "" when it gave none.
pub fn kairo_build_id() -> string {
    return string(
        unsafe ((kairo::build_id_string() as unsafe *const u8) as *const u8),
    )
}
