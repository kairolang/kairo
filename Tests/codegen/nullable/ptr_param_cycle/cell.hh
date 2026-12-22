#pragma once
struct OnlyDeclared;
template <class T> struct Cell { T v; };
template <class T> struct Pointee;
template <class T> struct Pointee<T*> { using type = T; };
template <class P> struct Through { typename Pointee<P>::type v; };
