#pragma once

template <class T> int size_class(T v) {
  return v.n / (sizeof(T) - sizeof(T));
}
