/* Strong external definitions in a C header with no extern "C" guard of its
   own: `ffi "c"` puts it inside one. */
int odr_c_add(int a, int b) { return a + b; }
int odr_c_base = 40;
