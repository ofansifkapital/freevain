// SPDX-License-Identifier: GPL-3.0-or-later
// freevain.cu - searches for a public number that gives a wanted address.
//
//   id = blake3( code_hash[32] || public_key[32] || number[8, lowest byte first] )
//
// The input is 72 bytes: one chunk of two blocks. The first block is the same
// for every try, so the host works it out once. Each try is one compression
// of the second block. No secret is read, made or printed here.
//
// The card compares only the first 8 bytes of the hash with the ranges. What
// it reports is therefore a CANDIDATE. The wrapper (./freevain) works out the
// address again with the official BLAKE3 and decides.
//
// Run:  cuda/freevain-gpu <code_hex64> <key_hex64> <ranges.bin> <start>
//       ranges.bin: uint32 count, then count * (32-byte lo || 32-byte hi),
//       big-endian, sorted by lo, disjoint.
// Out, one per line:  gpu <name> | hit <number> | progress <tried> <seconds> <next>
//                     | next <number>   (every number below it was tried)
#include <algorithm>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <cuda_runtime.h>
#include "blake3_64.cuh"

typedef unsigned long long u64;

#define CUDA_CHECK(x) do{ cudaError_t e=(x); if(e!=cudaSuccess){ \
  fprintf(stderr,"CUDA error %s at %s:%d\n",cudaGetErrorString(e),__FILE__,__LINE__); exit(1);} }while(0)

#define MAX_HITS 4096
#define WORK 1024u            // numbers per thread and launch
#define THREADS 256u

struct Hits { unsigned int count; unsigned int offset[MAX_HITS]; };
struct State { b3u32 cv[8]; };

__device__ __forceinline__ static b3u32 rotr(b3u32 x,int n){ return __funnelshift_r(x,x,n); }
#define G(a,b,c,d,x,y) \
  a+=b+(x); d=rotr(d^a,16); c+=d; b=rotr(b^c,12); \
  a+=b+(y); d=rotr(d^a,8);  c+=d; b=rotr(b^c,7);
#define ROUND(a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p) \
  G(v0,v4,v8,v12,a,b) G(v1,v5,v9,v13,c,d) G(v2,v6,v10,v14,e,f) G(v3,v7,v11,v15,g,h) \
  G(v0,v5,v10,v15,i,j) G(v1,v6,v11,v12,k,l) G(v2,v7,v8,v13,m,n) G(v3,v4,v9,v14,o,p)

// First 8 bytes of the id, as a big-endian integer. Only words 0 and 1 of the
// message are not zero, so their place in each round is written out by hand
// (the BLAKE3 permutation applied 0 to 6 times).
__device__ __forceinline__ static u64 id_top(const State &s,b3u32 A,b3u32 B){
  b3u32 v0=s.cv[0],v1=s.cv[1],v2=s.cv[2],v3=s.cv[3],v4=s.cv[4],v5=s.cv[5],v6=s.cv[6],v7=s.cv[7];
  b3u32 v8=0x6A09E667u,v9=0xBB67AE85u,v10=0x3C6EF372u,v11=0xA54FF53Au;
  b3u32 v12=0,v13=0,v14=8,v15=2u|8u;      // length 8, CHUNK_END | ROOT
  ROUND(A,B,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
  ROUND(0,0,0,0,0,A,0,0,B,0,0,0,0,0,0,0)
  ROUND(0,0,0,0,0,0,0,0,0,0,0,A,0,0,0,B)
  ROUND(0,0,0,0,0,0,0,0,0,A,0,0,0,0,B,0)
  ROUND(0,0,0,0,0,0,0,0,0,0,0,0,A,B,0,0)
  ROUND(0,0,0,0,0,0,0,B,0,0,A,0,0,0,0,0)
  ROUND(0,0,0,A,B,0,0,0,0,0,0,0,0,0,0,0)
  b3u32 w0=v0^v8,w1=v1^v9;
  // the id's bytes are little-endian words; turn them into one big-endian value
  w0=__byte_perm(w0,0,0x0123); w1=__byte_perm(w1,0,0x0123);
  return ((u64)w0<<32)|w1;
}

__global__ void search_kernel(State s,u64 start,const u64 *lo,const u64 *hi,int n,Hits *hits){
  unsigned int first=(blockIdx.x*blockDim.x+threadIdx.x)*WORK;
  for(unsigned int w=0;w<WORK;++w){
    u64 num=start+first+w;
    u64 h=id_top(s,(b3u32)num,(b3u32)(num>>32));
    int a=0,b=n;                                // last lo <= h
    while(a<b){ int m=(a+b)>>1; if(lo[m]<=h) a=m+1; else b=m; }
    if(a>0 && h<=hi[a-1]){
      unsigned int k=atomicAdd(&hits->count,1u);
      if(k<MAX_HITS) hits->offset[k]=first+w;
    }
  }
}

// ------------------------------- host -------------------------------------
static volatile sig_atomic_t g_stop=0;
static void on_signal(int){ g_stop=1; }

// Chaining value after the first block (code hash || key), flag CHUNK_START.
static State first_block(const b3u8 *code,const b3u8 *key){
  b3u8 in[64]; memcpy(in,code,32); memcpy(in+32,key,32);
  b3u32 m[16],v[16];
  for(int i=0;i<16;i++) m[i]=(b3u32)in[4*i]|((b3u32)in[4*i+1]<<8)|((b3u32)in[4*i+2]<<16)|((b3u32)in[4*i+3]<<24);
  for(int i=0;i<8;i++) v[i]=B3_IV_H[i];
  for(int i=0;i<4;i++) v[8+i]=B3_IV_H[i];
  v[12]=0; v[13]=0; v[14]=64; v[15]=1;
  for(int r=0;r<7;r++){
    b3_round(v,m);
    b3u32 t[16]; for(int i=0;i<16;i++) t[i]=m[b3_perm(i)];
    memcpy(m,t,sizeof m);
  }
  State s; for(int i=0;i<8;i++) s.cv[i]=v[i]^v[i+8];
  return s;
}

struct Card { u64 *lo,*hi; int n; Hits *hits; };

static Card make_card(const std::vector<u64> &lo,const std::vector<u64> &hi){
  Card c; c.n=(int)lo.size(); size_t z=lo.size()*sizeof(u64);
  CUDA_CHECK(cudaMalloc(&c.lo,z)); CUDA_CHECK(cudaMemcpy(c.lo,lo.data(),z,cudaMemcpyHostToDevice));
  CUDA_CHECK(cudaMalloc(&c.hi,z)); CUDA_CHECK(cudaMemcpy(c.hi,hi.data(),z,cudaMemcpyHostToDevice));
  CUDA_CHECK(cudaMalloc(&c.hits,sizeof(Hits)));
  return c;
}
static void free_card(Card &c){ cudaFree(c.lo); cudaFree(c.hi); cudaFree(c.hits); }

// Tries blocks*THREADS*WORK numbers from `start`. Returns how many candidates
// there were; `out` gets them in order, unless there were more than MAX_HITS.
static unsigned int launch(const Card &c,const State &s,u64 start,unsigned int blocks,std::vector<u64> &out){
  unsigned int zero=0,count=0;
  CUDA_CHECK(cudaMemcpy(&c.hits->count,&zero,sizeof zero,cudaMemcpyHostToDevice));
  search_kernel<<<blocks,THREADS>>>(s,start,c.lo,c.hi,c.n,c.hits);
  CUDA_CHECK(cudaGetLastError());
  CUDA_CHECK(cudaDeviceSynchronize());
  CUDA_CHECK(cudaMemcpy(&count,&c.hits->count,sizeof count,cudaMemcpyDeviceToHost));
  out.clear();
  if(count && count<=MAX_HITS){
    std::vector<unsigned int> off(count);
    CUDA_CHECK(cudaMemcpy(off.data(),c.hits->offset,count*sizeof(unsigned int),cudaMemcpyDeviceToHost));
    std::sort(off.begin(),off.end());
    for(unsigned int o:off) out.push_back(start+o);
  }
  return count;
}

// The card must find exactly these numbers. Code hash = bytes 00..1f, key =
// bytes 20..3f. The expected first 8 bytes come from the official blake3.
static void self_test(){
  static const struct { u64 num,top; } T[3]={
    {0ull,0xc1b17239dde5b4b5ull},{1ull,0x42c94e5325b7b3fbull},{0x0123456789abcdefull,0xedc285d782d3eaaaull}};
  b3u8 code[32],key[32];
  for(int i=0;i<32;i++){ code[i]=(b3u8)i; key[i]=(b3u8)(32+i); }
  State s=first_block(code,key);
  for(auto &t:T){
    Card c=make_card({t.top},{t.top});
    std::vector<u64> got;
    launch(c,s,t.num<1000?0:t.num-1000,1,got);
    free_card(c);
    if(got.size()!=1||got[0]!=t.num){ fprintf(stderr,"SELF-TEST FAILED for number %llu\n",t.num); exit(1); }
  }
}

static bool unhex32(const char *h,b3u8 *out){
  if(strlen(h)!=64||strspn(h,"0123456789abcdefABCDEF")!=64) return false;
  for(int i=0;i<32;i++){ unsigned int b; sscanf(h+2*i,"%2x",&b); out[i]=(b3u8)b; }
  return true;
}

int main(int argc,char **argv){
  setvbuf(stdout,NULL,_IOLBF,0);
  if(argc!=5){ fprintf(stderr,"usage: %s <code_hex64> <key_hex64> <ranges.bin> <start>\n",argv[0]); return 2; }
  b3u8 code[32],key[32];
  if(!unhex32(argv[1],code)||!unhex32(argv[2],key)){ fprintf(stderr,"code and key must be 64 hex characters\n"); return 2; }
  u64 next=strtoull(argv[4],NULL,10);

  std::vector<u64> lo,hi;
  { FILE *f=fopen(argv[3],"rb"); unsigned int n=0; b3u8 r[64];
    if(!f||fread(&n,4,1,f)!=1||n==0){ fprintf(stderr,"bad ranges file\n"); return 2; }
    for(unsigned int i=0;i<n;i++){
      if(fread(r,64,1,f)!=1){ fprintf(stderr,"short ranges file\n"); return 2; }
      u64 a=0,b=0; for(int k=0;k<8;k++){ a=a<<8|r[k]; b=b<<8|r[32+k]; }
      // Two ranges can meet inside one 8-byte value: join them, so that the
      // search for the last lo <= h stays exact.
      if(!hi.empty()&&a<=hi.back()) hi.back()=std::max(hi.back(),b);
      else { lo.push_back(a); hi.push_back(b); }
    }
    fclose(f); }

  CUDA_CHECK(cudaSetDeviceFlags(cudaDeviceScheduleBlockingSync));
  cudaDeviceProp prop; CUDA_CHECK(cudaGetDeviceProperties(&prop,0));
  printf("gpu %s\n",prop.name);
  self_test();
  signal(SIGINT,on_signal); signal(SIGTERM,on_signal);

  State s=first_block(code,key);
  Card c=make_card(lo,hi);
  unsigned int blocks=64; const unsigned int max_blocks=8192;   // 2^31 numbers
  typedef std::chrono::steady_clock clk;
  auto t0=clk::now(),shown=t0; u64 tried=0; std::vector<u64> got;
  while(!g_stop){
    u64 size=(u64)blocks*THREADS*WORK;
    if(next>~0ull-size){ fprintf(stderr,"no numbers left\n"); break; }
    auto a=clk::now();
    unsigned int count=launch(c,s,next,blocks,got);
    if(count>MAX_HITS){                          // too many to keep: again, smaller
      if(blocks==1){ fprintf(stderr,"the word is too short for this search\n"); return 1; }
      blocks/=2; continue;
    }
    for(u64 g:got) printf("hit %llu\n",g);
    next+=size; tried+=size;
    auto b=clk::now();
    if(std::chrono::duration<double>(b-shown).count()>=1.0){
      printf("progress %llu %.3f %llu\n",tried,std::chrono::duration<double>(b-t0).count(),next);
      shown=b;
    }
    // Grow until a launch takes a good part of a second, but not after hits.
    if(count<MAX_HITS/4 && blocks<max_blocks && std::chrono::duration<double>(b-a).count()<0.1) blocks*=2;
  }
  printf("next %llu\n",next);
  free_card(c);
  return 0;
}
