typedef struct { int a, b; } Pair;

Pair c_pair(int a) { Pair r = { a, a + 1 }; return r; }
Pair c_plain(int a) { Pair r = { a, a + 2 }; return r; }
