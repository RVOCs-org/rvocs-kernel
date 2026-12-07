// p2p_bw_multi.hip - P2P matrix + bandwidth probe for N GPUs (R9700 / gfx1201)
// Build: hipcc --offload-arch=gfx1201 -O2 -o p2p_bw_multi p2p_bw_multi.hip
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#define SOFT(x, msg) do { hipError_t e_ = (x); if (e_ != hipSuccess) { \
    printf("WARN %s: %s\n", msg, hipGetErrorString(e_)); } } while(0)
#define HARD(x) do { hipError_t e_ = (x); if (e_ != hipSuccess) { \
    printf("FATAL %s @%d: %s\n", #x, __LINE__, hipGetErrorString(e_)); exit(2);} } while(0)

static double bench_peer(char *dst, int dstDev, char *src, int srcDev, size_t sz, int iters) {
    hipStream_t s; hipEvent_t e0, e1;
    HARD(hipSetDevice(srcDev));
    HARD(hipStreamCreate(&s));
    HARD(hipEventCreate(&e0)); HARD(hipEventCreate(&e1));
    for (int i = 0; i < 3; i++) HARD(hipMemcpyPeerAsync(dst, dstDev, src, srcDev, sz, s));
    HARD(hipStreamSynchronize(s));
    HARD(hipEventRecord(e0, s));
    for (int i = 0; i < iters; i++) HARD(hipMemcpyPeerAsync(dst, dstDev, src, srcDev, sz, s));
    HARD(hipEventRecord(e1, s));
    HARD(hipEventSynchronize(e1));
    float ms = 0; HARD(hipEventElapsedTime(&ms, e0, e1));
    hipStreamDestroy(s); hipEventDestroy(e0); hipEventDestroy(e1);
    return (double)sz * iters / (ms / 1000.0) / 1e9;
}

static double bench_d2d(char *dst, char *src, size_t sz, int iters) {
    hipStream_t s; hipEvent_t e0, e1;
    HARD(hipStreamCreate(&s));
    HARD(hipEventCreate(&e0)); HARD(hipEventCreate(&e1));
    for (int i = 0; i < 3; i++) HARD(hipMemcpyAsync(dst, src, sz, hipMemcpyDeviceToDevice, s));
    HARD(hipStreamSynchronize(s));
    HARD(hipEventRecord(e0, s));
    for (int i = 0; i < iters; i++) HARD(hipMemcpyAsync(dst, src, sz, hipMemcpyDeviceToDevice, s));
    HARD(hipEventRecord(e1, s));
    HARD(hipEventSynchronize(e1));
    float ms = 0; HARD(hipEventElapsedTime(&ms, e0, e1));
    hipStreamDestroy(s); hipEventDestroy(e0); hipEventDestroy(e1);
    return (double)sz * iters / (ms / 1000.0) / 1e9;
}

int main(int argc, char **argv) {
    size_t SZ = 256ull << 20;
    int ITERS = 20;
    if (argc > 1) SZ = (size_t)atol(argv[1]) << 20;
    if (argc > 2) ITERS = atoi(argv[2]);

    int n = 0;
    HARD(hipGetDeviceCount(&n));
    printf("devices=%d size=%zuMB iters=%d\n", n, SZ >> 20, ITERS);
    if (n < 2) { printf("need >=2 GPUs\n"); return 1; }

    char (*busid)[32] = (char (*)[32])calloc(n, 32);
    for (int i = 0; i < n; i++) {
        HARD(hipSetDevice(i));
        HARD(hipDeviceGetPCIBusId(busid[i], 32, i));
        hipDeviceProp_t p; HARD(hipGetDeviceProperties(&p, i));
        printf("dev%d bus=%s name=%s mem=%.1fGB\n", i, busid[i], p.name,
               p.totalGlobalMem / 1073741824.0);
    }

    int can[16][16];
    memset(can, 0, sizeof(can));
    printf("--- CanAccessPeer ---\n");
    for (int a = 0; a < n; a++)
        for (int b = 0; b < n; b++) {
            if (a == b) continue;
            HARD(hipDeviceCanAccessPeer(&can[a][b], a, b));
            printf("  %d -> %d : %s\n", a, b, can[a][b] ? "YES" : "NO");
        }

    char **buf = (char **)calloc(n, sizeof(char *));
    for (int i = 0; i < n; i++) {
        HARD(hipSetDevice(i));
        HARD(hipMalloc(&buf[i], SZ));
        HARD(hipMemset(buf[i], i + 1, SZ));
    }
    for (int a = 0; a < n; a++)
        for (int b = 0; b < n; b++) {
            if (a == b || !can[a][b]) continue;
            HARD(hipSetDevice(b));
            SOFT(hipDeviceEnablePeerAccess(a, 0), "EnablePeerAccess");
        }

    printf("--- Peer copy bandwidth (dst<-src, GB/s) ---\n");
    for (int a = 0; a < n; a++)
        for (int b = 0; b < n; b++) {
            if (a == b || !can[a][b]) continue;
            double g = bench_peer(buf[b], b, buf[a], a, SZ, ITERS);
            printf("  %d->%d %8.2f GB/s\n", a, b, g);
        }

    printf("--- Same-device D2D reference (dev0) ---\n");
    char *t0 = NULL;
    HARD(hipSetDevice(0)); HARD(hipMalloc(&t0, SZ));
    printf("  dev0 d2d %8.2f GB/s\n", bench_d2d(t0, buf[0], SZ, ITERS));

    for (int i = 0; i < n; i++) { HARD(hipSetDevice(i)); hipFree(buf[i]); }
    printf("DONE\n");
    return 0;
}
