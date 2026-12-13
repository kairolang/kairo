/// --- The Kairo Project --------------------------- Support/NullAddr.k --- ///
///
///   The null test for a safe pointer that may still hold the null address.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// `p` holds the null address although its type says it cannot.
///
/// a `*T` is never null by the language rules, so `p == &null` on one is
/// SC389W (always false). this tree still has `*T` slots that hold null at
/// run time: fields not yet `*T?`, AST links filled in later, pointers taken
/// in from C++ unchecked. their tests go through here, one raw-pointer
/// compare, so the test stays a real one and every such slot is found by
/// this name. a slot that becomes `*T?` drops the call for `p?` /
/// `p == &null`.
pub inline fn <T> is_null_addr(p: *const T) -> bool {
    return unsafe (p as unsafe *const T) == &null
}

/// The null address as a `*T`: the initializer of a `*T` field filled in
/// after its object is built (an AST link the parser sets, a context wired
/// up by an init step). a `*T` has no default, so such a field says here
/// what it holds until then; a read before the fill is a null read. a field
/// that can stay unfilled for good belongs in `*T?`, grep this name for them.
pub inline fn <T> unset_ptr() -> *T {
    var raw: unsafe *T = &null
    return unsafe (raw as *T)
}
