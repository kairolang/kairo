#pragma once
// A container whose begin()/end() are raw pointers, so a call that deduces
// one iterator type from both sees the element type exactly.
template <typename T, unsigned N> struct PtrVec {
  T buf[N];
  unsigned n = 0;
  T *begin() { return buf; }
  T *end() { return buf + n; }
  void push_back(T v) { buf[n++] = v; }
};

template <typename It> int span_of(It a, It b) { return int(b - a); }
