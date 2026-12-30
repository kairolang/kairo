/// --- The Kairo Project ------------------ Lib/std/filesystem/module.k --- ///
///
///   std::filesystem: the filesystem, one module per area
///
///   The error types are sys::error's, so `std::filesystem::NotFound` and
///   `sys::error::NotFound` are one type.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

pub import sys::error::{
    AlreadyExists,
    ErrorKind,
    IoError,
    NotFound,
    PermissionDenied,
    Unsupported,
}
