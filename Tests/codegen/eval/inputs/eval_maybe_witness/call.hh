#pragma once

template <class F> int call_mk(F f, int x) { return f(x).n; }
template <class R> int call_ptr(R (*f)(int), int x) { return f(x).n; }
