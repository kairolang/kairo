// Strong external definitions: no `inline`, so the object of each TU that
// includes this header defines them.
int odr_add(int a, int b) { return a + b; }
int odr_base = 40;
