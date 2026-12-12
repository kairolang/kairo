#pragma once
extern "C" int c_sub(int a, int b);
extern "C" int c_throws(int a) noexcept(false);
int cxx_mul(int a, int b);
