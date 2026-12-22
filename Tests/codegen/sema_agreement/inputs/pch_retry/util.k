// The imported module of Tests/codegen/sema_agreement/interface_pch_retry.k:
// a generic body the interface PCH holds, and a comparison clang warns on.

pub fn chosen(x: i32) -> i32 { return x + 1 }
pub fn other(x: i32) -> i32 { return x + 100 }

pub fn <T> twice(x: T) -> i32 { return chosen(2) }

ffi "c" fn pch_retry_util(x: i32) -> bool = x == x

pub fn plain(x: i32) -> i32 { return if (pch_retry_util(x)) => x else => 1 }
