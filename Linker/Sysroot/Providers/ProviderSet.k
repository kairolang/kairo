/// --- The Kairo Project ------------------------ Providers/ProviderSet.k --- ///
///
///   Provider id -> provider. The only file that knows every provider.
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

import Sysroot::Provider::SysrootProvider
import Sysroot::Providers::Bundle::BundleProvider
import Sysroot::Providers::Glibc::GlibcProvider
import Sysroot::Providers::Mingw::MingwProvider
import Sysroot::Providers::Musl::MuslProvider
import Sysroot::Providers::Uefi::UefiProvider
import Sysroot::Providers::User::UserProvider
import Sysroot::Providers::Wasi::WasiProvider

pub class ProviderSet {
    /// A new provider for `id` (the caller destroys it); null for an
    /// unknown id. `input` is --input, which only the user provider reads.
    pub static fn make(const id: string, const input: string) -> *SysrootProvider? {
        if id == "musl" {
            return @create MuslProvider()
        }

        if id == "glibc" {
            return @create GlibcProvider()
        }

        if id == "mingw" {
            return @create MingwProvider()
        }

        if id == "wasi" {
            return @create WasiProvider()
        }

        if id == "uefi" {
            return @create UefiProvider()
        }

        if id == "bundle" {
            return @create BundleProvider()
        }

        if id == "user" {
            return @create UserProvider(input.copy())
        }

        return &null
    }
}
