#pragma once
// A class template whose second parameter defaults to a template over the
// first, as std::vector's allocator does.
template <class T> struct Tag {};
template <class T, class A = Tag<T>> struct Box { T v; };
