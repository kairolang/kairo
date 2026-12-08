/// What generated code calls when a call fails: the code is read here, never on the path
/// that succeeded. The fixture declares these and does not define them.

import module::error::*

/// The lowest value a raw Linux syscall returns for a failure, as an unsigned number.
pub const ERR_MIN: usize = (-4095 as isize) as usize

pub fn libc_code() -> i32
pub fn win_code() -> i32
pub fn efi_code(r: usize) -> i32
pub fn would_block(code: i32) -> bool
pub fn trap_misuse(code: i32)
pub fn fail_fs(code: i32) panic(FsError!)
pub fn interrupted_neg(r: isize) -> bool
pub fn interrupted_errno() -> bool
pub fn clamp_u32(n: usize) -> u32
pub fn clamp_max(n: usize, max: usize) -> usize
pub fn probe_enosys(r: isize) -> bool
pub fn probe_eperm(r: isize) -> bool
pub fn probe_blocked(r: isize) -> bool
pub fn oom()

// one per capture, with or without the handle trap, returning or not when interrupted
@cold_path @no_inline pub fn fs_neg(r: isize) panic(FsError!)
@cold_path @no_inline pub fn fs_neg_trap_intr(r: isize) panic(FsError!)
@cold_path @no_inline pub fn fs_errno() panic(FsError!)
@cold_path @no_inline pub fn fs_errno_intr() panic(FsError!)
@cold_path @no_inline pub fn fs_errno_trap_intr() panic(FsError!)
@cold_path @no_inline pub fn fs_bool_trap() panic(FsError!)
@cold_path @no_inline pub fn fs_efi_trap(r: usize) panic(FsError!)
