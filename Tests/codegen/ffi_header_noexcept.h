#pragma once
// C and C++ functions a Kairo file declares or defines again with `ffi`.
int boom(int x);
extern "C" int c_sure(int x) noexcept;
extern "C" int c_old(int x) throw();
extern "C" int c_maybe(int x) noexcept(false);
extern "C" int c_given(int x) noexcept;

namespace ffi_header_noexcept {
int cxx_sure(int x) noexcept;
int cxx_plain(int x);
} // namespace ffi_header_noexcept

int check();
int abort_c();
int abort_cxx();
