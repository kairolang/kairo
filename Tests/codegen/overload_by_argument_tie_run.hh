// An imported set where the better overload asks for a marked argument.
#pragma once
struct Base {};
template <class T> struct Box : Base {};
template <class T> inline int fill(Box<T> &, double) { return 1; }
inline int fill(const Base &, double) { return 2; }
