#pragma once
extern "C" int c_bare(int x);
extern "C" int c_bare2(int x);
namespace lib {
extern "C" int c_ns(int x);
extern "C" int c_ns2(int x);
} // namespace lib
