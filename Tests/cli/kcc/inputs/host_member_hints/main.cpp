#include "values.k"

int main() {
    auto a = values::find(1);
    values::Account acct;
    a.has_value();
    *a;
    const char *owner = acct.owner.c_str();
    return 0;
}
