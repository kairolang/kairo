#pragma once
inline int made = 0;
struct Count {
    int v;
    Count() : v(1) { ++made; }
};
inline int numbers = 0;
inline int next_number() { return ++numbers; }
struct Numbered {
    int v = next_number();
};
inline int cell = 1;
[[gnu::const]] inline int &the_cell() { return cell; }
struct Four {
    int v[4] = {0, 0, 0, 0};
    [[gnu::pure]] int &ref(int i) { return v[i]; }
};
