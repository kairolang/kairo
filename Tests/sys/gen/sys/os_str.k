/// Platform strings: a borrowed `OsStr` and an owned `OsString`.

/// A borrowed platform string.
pub struct OsStr {
    pub var bytes: [const u8;]
    //@ raw linux, posix: unsafe *const u8 = c_path(self) <- os_str_from_c(r)
    //@ raw windows, uefi: unsafe *const u16 = wide_path(self) <- os_str_from_wide(r)
}

/// An owned platform string.
pub struct OsString {
    pub var bytes: [u8]
    //@ raw linux, posix: unsafe *u8 = c_path(as_os_str(self)) <- os_string_from_c(r)
    //@ raw windows: [u16;] = wide_units(self) <- os_string_from_wide(r)
    //@ raw uefi: [u8;] = self.bytes <- os_string_from_ucs2(r)
}

pub fn c_path(s: OsStr) -> unsafe *const u8
pub fn wide_path(s: OsStr) -> unsafe *const u16
pub fn wide_units(s: OsString) -> [const u16;]
pub fn as_os_str(s: OsString) -> OsStr
pub fn os_str_from_c(p: unsafe *const u8) -> OsStr
pub fn os_str_from_wide(p: unsafe *const u16) -> OsStr
pub fn os_string_from_c(p: unsafe *const u8) -> OsString
pub fn os_string_from_wide(s: [const u16;]) -> OsString
pub fn os_string_from_ucs2(s: [const u8;]) -> OsString
