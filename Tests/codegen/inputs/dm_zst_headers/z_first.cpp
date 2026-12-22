#include "z.hh"
#include "a.hh"
static_assert(__kairo_dm<z::Z>, "class");
static_assert(__kairo_dm<__kairo_zf<z::Z, 0, void>>, "field");
static_assert(__kairo_dm<z::Hold<z::Z>>, "record");

int main() { return 0; }
