struct F8 { float m0; float m1; };
struct K8 { int m0; int m1; };
struct BO { _Bool a, b; };
struct I8 { int m0; int m1; };
typedef unsigned char *P_NU;

typedef struct F8 (*f_F8)(struct F8);
void t_F8(f_F8 f);
struct F8 cb_F8(struct F8 v);
struct F8 own_F8(struct F8 v) { return v; }
struct F8 c_F8(f_F8 f, struct F8 v) { return f(v); }
typedef struct K8 (*f_K8)(struct K8);
void t_K8(f_K8 f);
struct K8 cb_K8(struct K8 v);
struct K8 own_K8(struct K8 v) { return v; }
struct K8 c_K8(f_K8 f, struct K8 v) { return f(v); }
typedef struct BO (*f_BO)(struct BO);
void t_BO(f_BO f);
struct BO cb_BO(struct BO v);
struct BO own_BO(struct BO v) { return v; }
struct BO c_BO(f_BO f, struct BO v) { return f(v); }
typedef P_NU (*f_NU)(P_NU);
void t_NU(f_NU f);
P_NU cb_NU(P_NU v);
P_NU own_NU(P_NU v) { return v; }
P_NU c_NU(f_NU f, P_NU v) { return f(v); }
typedef struct I8 (*f_I8)(struct I8);
void t_I8(f_I8 f);
struct I8 cb_I8(struct I8 v);
struct I8 own_I8(struct I8 v) { return v; }
struct I8 c_I8(f_I8 f, struct I8 v) { return f(v); }

void hand_over(void) {
    t_F8(cb_F8);
    t_K8(cb_K8);
    t_BO(cb_BO);
    t_NU(cb_NU);
    t_I8(cb_I8);
}
