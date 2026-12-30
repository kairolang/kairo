// oracle for generic-constraint-overloads.k
template <class T> concept Loud  = requires(const T x) { x.shout(); };
template <class T> concept Quiet = requires(const T x) { x.hush(); };

template <class T> int g(T x) requires(sizeof(T) == 4) { return 1; }
template <class T> int g(T x) requires(sizeof(T) == 8) { return 2; }

template <class T> int h(T x) requires Loud<T> && Quiet<T> { return 1; }
template <class T> int h(T x) requires Quiet<T> && Loud<T> { return 2; }

int main() { return 0; }
