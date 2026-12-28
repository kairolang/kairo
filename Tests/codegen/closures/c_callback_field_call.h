#pragma once
typedef int (*field_op)(int);
struct field_ops {
    field_op act;
    field_op tab[2];
};
