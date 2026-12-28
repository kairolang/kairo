typedef float v4f __attribute__((vector_size(16)));
struct F8 { float m0; float m1; };
struct F12 { float m0; float m1; float m2; };
struct F16 { double m0; double m1; };
struct F16x4 { float m0; float m1; float m2; float m3; };
struct F24 { double m0; double m1; double m2; };
struct F32 { double m0; double m1; double m2; double m3; };
struct F20 { float m0; float m1; float m2; float m3; float m4; };
struct I8 { int m0; int m1; };
struct I12 { int m0; int m1; int m2; };
struct I16 { int m0; int m1; int m2; int m3; };
struct I24 { long long m0; long long m1; long long m2; };
struct M8 { int m0; float m1; };
struct M12 { float m0; int m1; float m2; };
struct M16 { long long m0; double m1; };
struct M24 { double m0; long long m1; double m2; };
struct N12 { struct F8 m0; float m1; };
struct N16 { struct F8 m0; struct F8 m1; };
struct N24 { struct F16 m0; double m1; };
struct NI12 { struct I8 m0; int m1; };
struct AF8 { float m0[2]; };
struct AF12 { float m0[3]; };
struct AF16 { double m0[2]; };
struct AF24 { double m0[3]; };
struct AI16 { int m0[4]; };
struct K1 { signed char m0; };
struct K3 { signed char m0; signed char m1; signed char m2; };
struct K4 { int m0; };
struct K8 { int m0; int m1; };
struct K12 { int m0; int m1; int m2; };
struct K16 { long long m0; long long m1; };
struct K32 { long long m0; long long m1; long long m2; long long m3; };
struct KF8 { float m0; float m1; };
struct KN { struct K8 m0; };
struct CT { int m0; };
struct UF { union { float a; float b; } u; };
struct HU { struct UF u; float c; };
struct CL { float a, b; };
struct PRV { int a; };
struct PUB { int a; };
struct DRV { int a; };
struct CF { float a, b; };
struct CS { int a; };
struct WC { struct CS k; };
struct GI { float a, b; };
struct VS { v4f a, b; };
struct VCT { v4f a; };
struct __attribute__((aligned(16))) AL { float a, b; };
struct BO { _Bool a, b; };
struct MX { float a; _Bool b; };
struct PT { int *p; };
struct FN { int (*f)(int); };
struct Pay { unsigned char t; union { float x; int y; } u; };
struct FDR { struct CL m0; float c; };
struct PRO { int a; };
struct PRS { int a, b; };
struct HU1 { struct UF u; };
struct DEL { int a, b; };
struct TB { _Bool a, b; };
struct TU { unsigned char a, b; };
struct TF3 { float a, b, c; };
struct TI3 { int a, b, c; };
struct TP { int *a, *b; };
struct TF { float a, b; };
struct TI { int a, b; };
struct NB { unsigned char a; };
struct NI { unsigned char t; int v; };
struct NF { unsigned char t; struct F8 v; };
typedef int *P_NP;
typedef unsigned char *P_NU;
struct SL { int *p; __SIZE_TYPE__ n; };

struct F8 r_F8(void);
void a_F8(struct F8 v);
struct F8 d_F8(struct F8 v) { return v; }
struct F12 r_F12(void);
void a_F12(struct F12 v);
struct F12 d_F12(struct F12 v) { return v; }
struct F16 r_F16(void);
void a_F16(struct F16 v);
struct F16 d_F16(struct F16 v) { return v; }
struct F16x4 r_F16x4(void);
void a_F16x4(struct F16x4 v);
struct F16x4 d_F16x4(struct F16x4 v) { return v; }
struct F24 r_F24(void);
void a_F24(struct F24 v);
struct F24 d_F24(struct F24 v) { return v; }
struct F32 r_F32(void);
void a_F32(struct F32 v);
struct F32 d_F32(struct F32 v) { return v; }
struct F20 r_F20(void);
void a_F20(struct F20 v);
struct F20 d_F20(struct F20 v) { return v; }
struct I8 r_I8(void);
void a_I8(struct I8 v);
struct I8 d_I8(struct I8 v) { return v; }
struct I12 r_I12(void);
void a_I12(struct I12 v);
struct I12 d_I12(struct I12 v) { return v; }
struct I16 r_I16(void);
void a_I16(struct I16 v);
struct I16 d_I16(struct I16 v) { return v; }
struct I24 r_I24(void);
void a_I24(struct I24 v);
struct I24 d_I24(struct I24 v) { return v; }
struct M8 r_M8(void);
void a_M8(struct M8 v);
struct M8 d_M8(struct M8 v) { return v; }
struct M12 r_M12(void);
void a_M12(struct M12 v);
struct M12 d_M12(struct M12 v) { return v; }
struct M16 r_M16(void);
void a_M16(struct M16 v);
struct M16 d_M16(struct M16 v) { return v; }
struct M24 r_M24(void);
void a_M24(struct M24 v);
struct M24 d_M24(struct M24 v) { return v; }
struct N12 r_N12(void);
void a_N12(struct N12 v);
struct N12 d_N12(struct N12 v) { return v; }
struct N16 r_N16(void);
void a_N16(struct N16 v);
struct N16 d_N16(struct N16 v) { return v; }
struct N24 r_N24(void);
void a_N24(struct N24 v);
struct N24 d_N24(struct N24 v) { return v; }
struct NI12 r_NI12(void);
void a_NI12(struct NI12 v);
struct NI12 d_NI12(struct NI12 v) { return v; }
struct AF8 r_AF8(void);
void a_AF8(struct AF8 v);
struct AF8 d_AF8(struct AF8 v) { return v; }
struct AF12 r_AF12(void);
void a_AF12(struct AF12 v);
struct AF12 d_AF12(struct AF12 v) { return v; }
struct AF16 r_AF16(void);
void a_AF16(struct AF16 v);
struct AF16 d_AF16(struct AF16 v) { return v; }
struct AF24 r_AF24(void);
void a_AF24(struct AF24 v);
struct AF24 d_AF24(struct AF24 v) { return v; }
struct AI16 r_AI16(void);
void a_AI16(struct AI16 v);
struct AI16 d_AI16(struct AI16 v) { return v; }
struct K1 r_K1(void);
void a_K1(struct K1 v);
struct K1 d_K1(struct K1 v) { return v; }
struct K3 r_K3(void);
void a_K3(struct K3 v);
struct K3 d_K3(struct K3 v) { return v; }
struct K4 r_K4(void);
void a_K4(struct K4 v);
struct K4 d_K4(struct K4 v) { return v; }
struct K8 r_K8(void);
void a_K8(struct K8 v);
struct K8 d_K8(struct K8 v) { return v; }
struct K12 r_K12(void);
void a_K12(struct K12 v);
struct K12 d_K12(struct K12 v) { return v; }
struct K16 r_K16(void);
void a_K16(struct K16 v);
struct K16 d_K16(struct K16 v) { return v; }
struct K32 r_K32(void);
void a_K32(struct K32 v);
struct K32 d_K32(struct K32 v) { return v; }
struct KF8 r_KF8(void);
void a_KF8(struct KF8 v);
struct KF8 d_KF8(struct KF8 v) { return v; }
struct KN r_KN(void);
void a_KN(struct KN v);
struct KN d_KN(struct KN v) { return v; }
struct CT r_CT(void);
void a_CT(struct CT v);
struct CT d_CT(struct CT v) { return v; }
struct UF r_UF(void);
void a_UF(struct UF v);
struct UF d_UF(struct UF v) { return v; }
struct HU r_HU(void);
void a_HU(struct HU v);
struct HU d_HU(struct HU v) { return v; }
struct CL r_CL(void);
void a_CL(struct CL v);
struct CL d_CL(struct CL v) { return v; }
struct PRV r_PRV(void);
void a_PRV(struct PRV v);
struct PRV d_PRV(struct PRV v) { return v; }
struct PUB r_PUB(void);
void a_PUB(struct PUB v);
struct PUB d_PUB(struct PUB v) { return v; }
struct DRV r_DRV(void);
void a_DRV(struct DRV v);
struct DRV d_DRV(struct DRV v) { return v; }
struct CF r_CF(void);
void a_CF(struct CF v);
struct CF d_CF(struct CF v) { return v; }
struct CS r_CS(void);
void a_CS(struct CS v);
struct CS d_CS(struct CS v) { return v; }
struct WC r_WC(void);
void a_WC(struct WC v);
struct WC d_WC(struct WC v) { return v; }
struct GI r_GI(void);
void a_GI(struct GI v);
struct GI d_GI(struct GI v) { return v; }
struct VS r_VS(void);
void a_VS(struct VS v);
struct VS d_VS(struct VS v) { return v; }
struct VCT r_VCT(void);
void a_VCT(struct VCT v);
struct VCT d_VCT(struct VCT v) { return v; }
struct AL r_AL(void);
void a_AL(struct AL v);
struct AL d_AL(struct AL v) { return v; }
struct BO r_BO(void);
void a_BO(struct BO v);
struct BO d_BO(struct BO v) { return v; }
struct MX r_MX(void);
void a_MX(struct MX v);
struct MX d_MX(struct MX v) { return v; }
struct PT r_PT(void);
void a_PT(struct PT v);
struct PT d_PT(struct PT v) { return v; }
struct FN r_FN(void);
void a_FN(struct FN v);
struct FN d_FN(struct FN v) { return v; }
struct Pay r_Pay(void);
void a_Pay(struct Pay v);
struct Pay d_Pay(struct Pay v) { return v; }
struct TF r_TF(void);
void a_TF(struct TF v);
struct TF d_TF(struct TF v) { return v; }
struct TI r_TI(void);
void a_TI(struct TI v);
struct TI d_TI(struct TI v) { return v; }
struct NB r_NB(void);
void a_NB(struct NB v);
struct NB d_NB(struct NB v) { return v; }
struct NI r_NI(void);
void a_NI(struct NI v);
struct NI d_NI(struct NI v) { return v; }
struct NF r_NF(void);
void a_NF(struct NF v);
struct NF d_NF(struct NF v) { return v; }
P_NP r_NP(void);
void a_NP(P_NP v);
P_NP d_NP(P_NP v) { return v; }
P_NU r_NU(void);
void a_NU(P_NU v);
P_NU d_NU(P_NU v) { return v; }
struct SL r_SL(void);
void a_SL(struct SL v);
struct SL d_SL(struct SL v) { return v; }
struct FDR r_FDR(void);
void a_FDR(struct FDR v);
struct FDR d_FDR(struct FDR v) { return v; }
struct PRO r_PRO(void);
void a_PRO(struct PRO v);
struct PRO d_PRO(struct PRO v) { return v; }
struct PRS r_PRS(void);
void a_PRS(struct PRS v);
struct PRS d_PRS(struct PRS v) { return v; }
struct HU1 r_HU1(void);
void a_HU1(struct HU1 v);
struct HU1 d_HU1(struct HU1 v) { return v; }
struct DEL r_DEL(void);
void a_DEL(struct DEL v);
struct DEL d_DEL(struct DEL v) { return v; }
struct TB r_TB(void);
void a_TB(struct TB v);
struct TB d_TB(struct TB v) { return v; }
struct TU r_TU(void);
void a_TU(struct TU v);
struct TU d_TU(struct TU v) { return v; }
struct TF3 r_TF3(void);
void a_TF3(struct TF3 v);
struct TF3 d_TF3(struct TF3 v) { return v; }
struct TI3 r_TI3(void);
void a_TI3(struct TI3 v);
struct TI3 d_TI3(struct TI3 v) { return v; }
struct TP r_TP(void);
void a_TP(struct TP v);
struct TP d_TP(struct TP v) { return v; }
unsigned char *r_pack(struct SL xs);

void use_all(void) {
    a_F8(d_F8(r_F8()));
    a_F12(d_F12(r_F12()));
    a_F16(d_F16(r_F16()));
    a_F16x4(d_F16x4(r_F16x4()));
    a_F24(d_F24(r_F24()));
    a_F32(d_F32(r_F32()));
    a_F20(d_F20(r_F20()));
    a_I8(d_I8(r_I8()));
    a_I12(d_I12(r_I12()));
    a_I16(d_I16(r_I16()));
    a_I24(d_I24(r_I24()));
    a_M8(d_M8(r_M8()));
    a_M12(d_M12(r_M12()));
    a_M16(d_M16(r_M16()));
    a_M24(d_M24(r_M24()));
    a_N12(d_N12(r_N12()));
    a_N16(d_N16(r_N16()));
    a_N24(d_N24(r_N24()));
    a_NI12(d_NI12(r_NI12()));
    a_AF8(d_AF8(r_AF8()));
    a_AF12(d_AF12(r_AF12()));
    a_AF16(d_AF16(r_AF16()));
    a_AF24(d_AF24(r_AF24()));
    a_AI16(d_AI16(r_AI16()));
    a_K1(d_K1(r_K1()));
    a_K3(d_K3(r_K3()));
    a_K4(d_K4(r_K4()));
    a_K8(d_K8(r_K8()));
    a_K12(d_K12(r_K12()));
    a_K16(d_K16(r_K16()));
    a_K32(d_K32(r_K32()));
    a_KF8(d_KF8(r_KF8()));
    a_KN(d_KN(r_KN()));
    a_CT(d_CT(r_CT()));
    a_UF(d_UF(r_UF()));
    a_HU(d_HU(r_HU()));
    a_CL(d_CL(r_CL()));
    a_PRV(d_PRV(r_PRV()));
    a_PUB(d_PUB(r_PUB()));
    a_DRV(d_DRV(r_DRV()));
    a_CF(d_CF(r_CF()));
    a_CS(d_CS(r_CS()));
    a_WC(d_WC(r_WC()));
    a_GI(d_GI(r_GI()));
    a_VS(d_VS(r_VS()));
    a_VCT(d_VCT(r_VCT()));
    a_AL(d_AL(r_AL()));
    a_BO(d_BO(r_BO()));
    a_MX(d_MX(r_MX()));
    a_PT(d_PT(r_PT()));
    a_FN(d_FN(r_FN()));
    a_Pay(d_Pay(r_Pay()));
    a_TF(d_TF(r_TF()));
    a_TI(d_TI(r_TI()));
    a_NB(d_NB(r_NB()));
    a_NI(d_NI(r_NI()));
    a_NF(d_NF(r_NF()));
    a_NP(d_NP(r_NP()));
    a_NU(d_NU(r_NU()));
    a_SL(d_SL(r_SL()));
    a_FDR(d_FDR(r_FDR()));
    a_PRO(d_PRO(r_PRO()));
    a_PRS(d_PRS(r_PRS()));
    a_HU1(d_HU1(r_HU1()));
    a_DEL(d_DEL(r_DEL()));
    a_TB(d_TB(r_TB()));
    a_TU(d_TU(r_TU()));
    a_TF3(d_TF3(r_TF3()));
    a_TI3(d_TI3(r_TI3()));
    a_TP(d_TP(r_TP()));
    struct SL xs = {0};
    r_pack(xs);
}
