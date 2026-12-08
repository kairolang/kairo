/// The process environment.

import module::os_str::*

eval if defined!(__UEFI__) {
    import os::uefi::proto

    static KAIRO_ENV_GUID: proto::EfiGuid = proto::EfiGuid { data: 0x4b6169726f }
}

/// The value of environment variable `name`, or null when it is not set.
//@ posix:   getenv(name)
//@ windows: GetEnvironmentVariableW(name, out buf[], cap); on ERROR_ENVVAR_NOT_FOUND => null
//@ uefi:    GetVariable(name, &KAIRO_ENV_GUID, null, out size, out buf[]); on EFI_NOT_FOUND => null
//@ else:    => null
//@ on any => crash
pub fn get(name: OsStr) -> OsString?
