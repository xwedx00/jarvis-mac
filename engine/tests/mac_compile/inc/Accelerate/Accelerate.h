// Stand-in written by hand, only what the engine uses. For checking on Linux whether the code compiles; not Apple's header.
#pragma once
enum CBLAS_ORDER { CblasRowMajor = 101 }; enum CBLAS_TRANSPOSE { CblasNoTrans = 111, CblasTrans = 112 };
extern "C" { void cblas_sgemm(CBLAS_ORDER, CBLAS_TRANSPOSE, CBLAS_TRANSPOSE, int, int, int, float, const float *, int, const float *, int, float, float *, int);
void cblas_sgemv(CBLAS_ORDER, CBLAS_TRANSPOSE, int, int, float, const float *, int, const float *, int, float, float *, int);
void vDSP_vclr(float *, long, unsigned long); void vvexpf(float *, const float *, const int *); void cblas_saxpy(int, float, const float *, int, float *, int); int BLASSetThreading(int); }
#define BLAS_THREADING_SINGLE_THREADED 1
#define BLAS_THREADING_MULTI_THREADED 0
