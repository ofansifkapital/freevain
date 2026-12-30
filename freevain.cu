// SPDX-License-Identifier: GPL-3.0-or-later
// The card's half of freevain. It looks for numbers where the first 8 bytes of
//
//   blake3( code_hash[32] || public_key[32] || number[8, lowest byte first] )
//
// lie in one of the given ranges. That makes a number a candidate: ./freevain
// works out the whole address again, with the official BLAKE3, and decides.
//
// Run:  freevain-gpu <code_hex> <key_hex> <start> <lo_hex> <hi_hex> [<lo_hex> <hi_hex> ...]
//       start is a multiple of 1024; ranges are sorted and do not overlap
// Out:  "hit <number>", and "next <number>" once every number below it was tried.
//       It runs until it is stopped.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <cuda_runtime.h>

typedef uint32_t u32;
typedef unsigned long long u64;

#define CHECK(x) do{ cudaError_t e=(x); if(e!=cudaSuccess){ \
  fprintf(stderr,"CUDA error: %s (line %d)\n",cudaGetErrorString(e),__LINE__); exit(1); } }while(0)

const u32 WORK=1024, THREADS=256, BLOCKS=8192;   // 2^31 numbers in one launch
const u32 MAX_HITS=1u<<20;

struct Block { u32 w[8]; };
struct Hits { u32 count, offset[MAX_HITS]; };

// The card's own instruction: written as two shifts, the search is 40% slower.
#ifdef __CUDA_ARCH__
#define ROTR(x,n) __funnelshift_r(x,x,n)
#else
#define ROTR(x,n) ((x)>>(n)|(x)<<(32-(n)))
#endif
#define G(a,b,c,d,x,y) \
  a+=b+(x); d=ROTR(d^a,16); c+=d; b=ROTR(b^c,12); \
  a+=b+(y); d=ROTR(d^a,8);  c+=d; b=ROTR(b^c,7);
#define ROUND(a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p) \
  G(v0,v4,v8,v12,M[a],M[b])  G(v1,v5,v9,v13,M[c],M[d]) \
  G(v2,v6,v10,v14,M[e],M[f]) G(v3,v7,v11,v15,M[g],M[h]) \
  G(v0,v5,v10,v15,M[i],M[j]) G(v1,v6,v11,v12,M[k],M[l]) \
  G(v2,v7,v8,v13,M[m],M[n])  G(v3,v4,v9,v14,M[o],M[p])

// BLAKE3 compression, block counter 0. The compiler drops what a caller does
// not use, and every addition of a message word that is always zero.
__host__ __device__ __forceinline__ static Block compress(const Block &cv,const u32 (&M)[16],u32 len,u32 flags){
  u32 v0=cv.w[0],v1=cv.w[1],v2=cv.w[2],v3=cv.w[3],v4=cv.w[4],v5=cv.w[5],v6=cv.w[6],v7=cv.w[7];
  u32 v8=0x6A09E667,v9=0xBB67AE85,v10=0x3C6EF372,v11=0xA54FF53A,v12=0,v13=0,v14=len,v15=flags;
  ROUND(0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15)
  ROUND(2,6,3,10,7,0,4,13,1,11,12,5,9,14,15,8)
  ROUND(3,4,10,12,13,2,7,14,6,5,9,0,11,15,8,1)
  ROUND(10,7,12,9,14,3,13,15,4,0,11,2,5,8,1,6)
  ROUND(12,13,9,11,15,10,14,8,7,2,5,3,0,1,6,4)
  ROUND(9,14,11,5,8,12,15,1,13,3,0,10,2,6,4,7)
  ROUND(11,15,5,0,1,9,8,6,14,10,2,12,3,4,7,13)
  return {{v0^v8,v1^v9,v2^v10,v3^v11,v4^v12,v5^v13,v6^v14,v7^v15}};
}

__global__ void search(Block cv,u64 start,const u64 *range,int n,const u32 *map,Hits *hits){
  const u32 first=(blockIdx.x*THREADS+threadIdx.x)*WORK;
  const u32 low=(u32)(start+first), high=(u32)((start+first)>>32);
  for(u32 i=0;i<WORK;i++){
    const u32 M[16]={low|i,high};
    Block id=compress(cv,M,8,2|8);                         // CHUNK_END | ROOT
    u32 top=__byte_perm(id.w[0],0,0x0123);
    if(!(map[top>>21]>>(top>>16&31)&1)) continue;          // refuses nearly all
    u64 h=(u64)top<<32|__byte_perm(id.w[1],0,0x0123);
    int a=0,b=n;                                           // the last lo <= h
    while(a<b){ int m=(a+b)/2; if(range[2*m]<=h) a=m+1; else b=m; }
    if(a && h<=range[2*a-1]){
      u32 k=atomicAdd(&hits->count,1);
      if(k<MAX_HITS) hits->offset[k]=first+i;
    }
  }
}

template<class T> static T *to_card(const std::vector<T> &v){
  T *p; CHECK(cudaMalloc(&p,v.size()*sizeof(T)));
  CHECK(cudaMemcpy(p,v.data(),v.size()*sizeof(T),cudaMemcpyHostToDevice));
  return p;
}

struct Search {
  Block cv; int n; u64 *range; u32 *map; Hits *hits;

  Search(const u32 (&code_and_key)[16],const std::vector<u64> &r) : n(r.size()/2) {
    const Block iv={{0x6A09E667,0xBB67AE85,0x3C6EF372,0xA54FF53A,0x510E527F,0x9B05688C,0x1F83D9AB,0x5BE0CD19}};
    cv=compress(iv,code_and_key,64,1);                     // CHUNK_START
    std::vector<u32> bits(2048);                           // which first 2 bytes can match
    for(int i=0;i<n;i++) for(u64 t=r[2*i]>>48;t<=r[2*i+1]>>48;t++) bits[t>>5]|=1u<<(t&31);
    range=to_card(r); map=to_card(bits);
    CHECK(cudaMalloc(&hits,sizeof(Hits)));
  }
  std::vector<u64> launch(u64 start,u32 blocks){
    CHECK(cudaMemset(hits,0,sizeof(u32)));
    search<<<blocks,THREADS>>>(cv,start,range,n,map,hits);
    u32 count; CHECK(cudaMemcpy(&count,&hits->count,sizeof(u32),cudaMemcpyDeviceToHost));
    if(count>MAX_HITS){ fprintf(stderr,"too many matches: the word is too short\n"); exit(1); }
    std::vector<u32> offset(count);
    if(count) CHECK(cudaMemcpy(offset.data(),hits->offset,count*sizeof(u32),cudaMemcpyDeviceToHost));
    std::sort(offset.begin(),offset.end());
    std::vector<u64> found;
    for(u32 o:offset) found.push_back(start+o);
    return found;
  }
};

// Code hash 00..1f, key 20..3f: for each number, the first 8 bytes of the hash
// from the official BLAKE3. The card must find that number and no other.
static void self_test(){
  static const u64 known[][2]={
    {0,0xc1b17239dde5b4b5},{1,0x42c94e5325b7b3fb},{0x0123456789abcdef,0xedc285d782d3eaaa}};
  u32 in[16]; for(u32 i=0;i<16;i++) in[i]=0x03020100+0x04040404*i;
  for(auto &k:known)
    if(Search(in,{k[1],k[1]}).launch(k[0]&~(u64)(WORK-1),1)!=std::vector<u64>{k[0]}){
      fprintf(stderr,"SELF-TEST FAILED: this card gives wrong results\n"); exit(1); }
}

int main(int argc,char **argv){
  if(argc<6||argc%2||strlen(argv[1])!=64||strlen(argv[2])!=64){ fprintf(stderr,"run ./freevain instead\n"); return 2; }
  setvbuf(stdout,NULL,_IOLBF,0);
  u32 in[16];
  for(int i=0;i<16;i++){ sscanf(argv[1+i/8]+i%8*8,"%8x",&in[i]); in[i]=__builtin_bswap32(in[i]); }
  std::vector<u64> range;
  for(int i=4;i<argc;i++) range.push_back(strtoull(argv[i],NULL,16));

  CHECK(cudaSetDeviceFlags(cudaDeviceScheduleBlockingSync));
  self_test();
  Search s(in,range);
  for(u64 next=strtoull(argv[3],NULL,10);;){
    for(u64 n:s.launch(next,BLOCKS)) printf("hit %llu\n",n);
    next+=(u64)BLOCKS*THREADS*WORK;
    printf("next %llu\n",next);
  }
}
