/// --- The Kairo Project -------------------------- Support/SourceHash.k --- ///
///
///   The hash that says whether a loaded source file has the same bytes, in
///   every record the compiler keeps from run to run.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Location::SourceManager::SourceManager
import Native::ObjCache::objcache_hash128_bytes

/// The hash of the bytes `sm` holds for `fid`, "" when they are not at hand
pub fn hash_source(sm: *SourceManager, fid: u32) -> string {
    var buf? = sm->get_buffer(fid)
    if buf == null || !buf.is_valid() {
        return ""
    }

    return objcache_hash128_bytes(buf.data(), buf.size())
}
