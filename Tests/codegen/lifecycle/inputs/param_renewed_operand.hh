#pragma once
#include <utility>

template <class T> void cxx_give(T &a, T &b) {
    a = std::move(b);
}

template <class T> void cxx_store(T *a, T &b) {
    *a = std::move(b);
}
