// SPDX-License-Identifier: GPL-3.0-or-later
// Searches for a Freenet contract address that starts with a word, in any mix of
// capitals, by changing a public number beside an existing public key:
//
//   address = base58( blake3( code_hash[32] || public_key[32] || number[8, lowest byte first] ) )
//
// The card compares only the first 8 bytes. The processor then works out the whole
// address again, with the official BLAKE3 (b3sum), and decides.
#include <algorithm>
#include <cctype>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <getopt.h>
#include <unistd.h>
#include <cuda_runtime.h>

typedef uint32_t u32;
typedef unsigned long long u64;

// Prints a message and ends with exit code 1.
#define die(...) do{ fprintf(stderr,__VA_ARGS__); fputc('\n',stderr); exit(1); }while(0)
#define CHECK(x) do{ cudaError_t e=(x); if(e!=cudaSuccess) \
  die("CUDA error: %s (line %d)",cudaGetErrorString(e),__LINE__); }while(0)

const u32 WORK=1024, THREADS=256, BLOCKS=8192;
const u64 LAUNCH=(u64)BLOCKS*THREADS*WORK;       // 2^31 numbers, 0.2 seconds
const u32 MAX_HITS=1u<<20;

// ---- The card: finds numbers where the first 8 bytes of the hash lie in one of
// the given ranges, which are sorted and do not overlap.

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

  Search(const std::string &code_and_key,const std::vector<u64> &r) : n(r.size()/2) {
    u32 in[16]; memcpy(in,code_and_key.data(),64);
    const Block iv={{0x6A09E667,0xBB67AE85,0x3C6EF372,0xA54FF53A,0x510E527F,0x9B05688C,0x1F83D9AB,0x5BE0CD19}};
    cv=compress(iv,in,64,1);                               // CHUNK_START
    std::vector<u32> bits(2048);                           // which first 2 bytes can match
    for(int i=0;i<n;i++) for(u64 t=r[2*i]>>48;t<=r[2*i+1]>>48;t++) bits[t>>5]|=1u<<(t&31);
    range=to_card(r); map=to_card(bits);
    CHECK(cudaMalloc(&hits,sizeof(Hits)));
  }
  // The numbers found, in order. The start is a multiple of WORK.
  std::vector<u64> launch(u64 start,u32 blocks){
    CHECK(cudaMemset(hits,0,sizeof(u32)));
    search<<<blocks,THREADS>>>(cv,start,range,n,map,hits);
    CHECK(cudaGetLastError());                             // a launch returns no error itself
    u32 count; CHECK(cudaMemcpy(&count,&hits->count,sizeof(u32),cudaMemcpyDeviceToHost));
    if(count>MAX_HITS) die("Too many matches: the word is too short.");
    std::vector<u32> offset(count);
    if(count) CHECK(cudaMemcpy(offset.data(),hits->offset,count*sizeof(u32),cudaMemcpyDeviceToHost));
    std::sort(offset.begin(),offset.end());
    std::vector<u64> found;
    for(u32 o:offset) found.push_back(start+o);
    return found;
  }
};

// ---- The processor: bytes are kept in a std::string.

typedef std::string string;
static const string B58="123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
static const string B64="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static string to_base58(string n){
  string s;
  size_t zeros=std::min(n.find_first_not_of('\0'),n.size());
  while(n.find_first_not_of('\0')!=n.npos){
    u32 rest=0;
    for(char &c:n){ rest=rest<<8|(uint8_t)c; c=rest/58; rest%=58; }
    s+=B58[rest];
  }
  s.append(zeros,'1');
  return string(s.rbegin(),s.rend());
}

// Always 32 bytes, highest first: all ff if the text stands for more.
static string from_base58(const string &s){
  string n(32,'\0');
  for(char c:s){
    u32 carry=B58.find(c);
    for(int i=31;i>=0;i--){ carry+=(uint8_t)n[i]*58; n[i]=carry; carry>>=8; }
    if(carry) return string(32,'\xff');
  }
  return n;
}

static string from_hex(const string &s){
  string raw;
  if(s.size()!=64||s.find_first_not_of("0123456789abcdefABCDEF")!=s.npos) return raw;
  for(int i=0;i<64;i+=2) raw+=(char)std::stoi(s.substr(i,2),0,16);
  return raw;
}

static u64 first8(const string &raw){ u64 n; memcpy(&n,raw.data(),8); return __builtin_bswap64(n); }

// The official BLAKE3, so that the card is not checked with its own code.
static string blake3(const string &data){
  FILE *out=tmpfile();
  if(!out) die("Cannot make a temporary file.");
  signal(SIGPIPE,SIG_IGN);                                 // if b3sum is missing
  FILE *in=popen(("b3sum --no-names >/dev/fd/"+std::to_string(fileno(out))).c_str(),"w");
  if(in){ fwrite(data.data(),1,data.size(),in); pclose(in); }
  signal(SIGPIPE,SIG_DFL);
  char hex[65]="";
  if(fscanf(out,"%64s",hex)!=1||from_hex(hex).empty()) die("b3sum does not work. Is it installed? sudo apt install b3sum");
  fclose(out);
  return from_hex(hex);
}

static string with_number(const string &key,u64 n){ return key+string((char*)&n,8); }

static std::vector<string> spellings(const string &word,bool exact){
  std::vector<string> all{""};
  for(size_t i=0;i<word.size();i++){
    string forms;
    for(char c:{toupper(word[i]),tolower(word[i])})
      if(B58.find(c)!=B58.npos&&forms.find(c)==forms.npos&&(!exact||c==word[i])) forms+=c;
    if(forms.empty()){
      size_t n=1; while((word[i+n]&0xc0)==0x80) n++;       // all bytes of a letter like é
      die("'%s' cannot be in an address. Addresses use only: %s",word.substr(i,n).c_str(),B58.c_str());
    }
    if(i>=10) continue;                                    // too long, refused below
    std::vector<string> longer;
    for(auto &s:all) for(char c:forms) longer.push_back(s+c);
    all=longer;
  }
  if(word.size()<3||word.size()>10||word[0]=='1') die("The word must have 3 to 10 characters, and not start with 1.");
  return all;
}

// Where addresses with these words lie: the first 8 bytes of each lowest and highest one.
static std::vector<u64> ranges(const std::vector<string> &words){
  std::vector<std::pair<u64,u64>> found;
  for(auto &word:words) for(int length:{43,44}){           // below 2^248, an address starts with 1
    u64 lo=first8(from_base58(word+string(length-word.size(),'1')));
    u64 hi=first8(from_base58(word+string(length-word.size(),'z')));
    if(hi>>56&&~lo) found.push_back({std::max(lo,(u64)1<<56),hi});
  }
  std::sort(found.begin(),found.end());
  std::vector<u64> flat;
  for(auto &r:found){ flat.push_back(r.first); flat.push_back(r.second); }
  return flat;
}

// What is in the file with this name. If there is none, the text itself.
static string read(const string &arg){
  std::ifstream f(arg,std::ios::binary);
  if(!f&&access(arg.c_str(),F_OK)) return arg;
  std::ostringstream all;
  if(!(all<<f.rdbuf())) die("%s is empty or cannot be read.",arg.c_str());
  return all.str();
}

static std::vector<string> split(const string &text){
  std::istringstream in(text);
  std::vector<string> parts;
  for(string s;in>>s;) parts.push_back(s);
  return parts;
}

static string bytes32(const std::vector<string> &parts,const char *what){
  string raw;
  if(parts.size()==1){
    raw=from_hex(parts[0]);
    if(raw.empty()&&to_base58(from_base58(parts[0]))==parts[0]) raw=from_base58(parts[0]);
  }
  if(raw.empty()) die("This is not %s.",what);
  return raw;
}

static string code_hash(const string &arg){
  const string wasm("\0asm",4);
  string data=read(arg);
  // fdev build puts 40 bytes before the code: the version, always 0, and the code hash.
  if(data.compare(0,8,string(8,'\0'))==0&&data.find(wasm,40)==40) data.erase(0,40);
  return data.compare(0,4,wasm)==0 ? blake3(data) : bytes32(split(data),"a .wasm file or a code hash");
}

static string public_key(const string &arg){
  string data=read(arg);
  if(data.find("PRIVATE KEY")!=data.npos)
    die("This is a SECRET key. Give only the public half, the file that ends in .pub.");
  auto parts=split(data);
  if(parts.size()>1&&parts[0]=="ssh-ed25519"&&parts[1].size()==68){
    const string before("\0\0\0\x0bssh-ed25519\0\0\0\x20",19);
    string raw; u32 bits=0;
    for(int i=0;i<68;i++){
      bits=bits<<6|(B64.find(parts[1][i])&63);
      if(i%4==3){ raw+=(char)(bits>>16); raw+=(char)(bits>>8); raw+=(char)bits; }
    }
    if(parts[1].find_first_not_of(B64)==string::npos&&raw.compare(0,19,before)==0) return raw.substr(19);
  }
  return bytes32(parts,"an ssh-ed25519 public key");
}

static u64 number(const char *text,const char *option){
  char *end; errno=0;
  u64 n=strtoull(text,&end,10);
  if(!isdigit(*text)||*end||errno||n>>63) die("%s must be a number from 0 to 9223372036854775807.",option);
  return n;
}

// Code hash 00..1f, key 20..3f: for each number, the first 8 bytes of the hash
// from the official BLAKE3. The card must find that number and no other.
static void self_test(){
  static const u64 known[][2]={
    {0,0xc1b17239dde5b4b5},{1,0x42c94e5325b7b3fb},{0x0123456789abcdef,0xedc285d782d3eaaa}};
  string in; for(char i=0;i<64;i++) in+=i;
  for(auto &k:known){
    if(first8(blake3(with_number(in,k[0])))!=k[1]) die("SELF-TEST FAILED: b3sum gives wrong results");
    if(Search(in,{k[1],k[1]}).launch(k[0]/WORK*WORK,1)!=std::vector<u64>{k[0]})
      die("SELF-TEST FAILED: this card gives wrong results");
  }
}

// Ctrl-C is held back, for b3sum too, and looked for here.
static bool interrupted(){ sigset_t s; sigpending(&s); return sigismember(&s,SIGINT); }

static const char USAGE[]=
  "Use: freevain WORD --contract CONTRACT --key KEY [--count N] [--start N] [--exact]\n\n"
  "Searches for a Freenet contract address that starts with a word, in any mix of\n"
  "capitals, by changing a public number beside an existing public key.\n"
  "The contract must accept 40 bytes of parameters (the key, then the number,\n"
  "lowest byte first) and ignore the last 8. No secret key is needed or made.\n\n"
  "  WORD                 for example: mineral\n"
  "  --contract CONTRACT  the .wasm file, the file that fdev build makes from it,\n"
  "                       or the code hash (hex or base58)\n"
  "  --key KEY            the PUBLIC key: a .pub file, its line, hex or base58\n"
  "  --count N            how many addresses to find (default 1)\n"
  "  --start N            go on from this number (default 0)\n"
  "  --exact              only the spelling you typed, not any mix of capitals\n";

int main(int argc,char **argv){
  static const option options[]={{"contract",1,0,'c'},{"key",1,0,'k'},{"count",1,0,'n'},
                                 {"start",1,0,'s'},{"exact",0,0,'e'},{"help",0,0,'h'},{}};
  const char *contract=0,*key_arg=0;
  u64 count=1,start=0; bool exact=false;
  for(int o;(o=getopt_long(argc,argv,"h",options,0))!=-1;)
    switch(o){
      case 'c': contract=optarg; break;
      case 'k': key_arg=optarg; break;
      case 'n': count=number(optarg,"--count"); break;
      case 's': start=number(optarg,"--start"); break;
      case 'e': exact=true; break;
      case 'h': fputs(USAGE,stdout); return 0;
      default: return 2;                                   // getopt_long has said why
    }
  if(optind!=argc-1||!contract||!key_arg){ fputs(USAGE,stderr); return 2; }

  const auto words=spellings(argv[optind],exact);
  const string code=code_hash(contract), key=public_key(key_arg);
  const auto range=ranges(words);
  double width=0; for(size_t i=0;i<range.size();i+=2) width+=range[i+1]-range[i]+1;
  const double average=0x1p64/width;
  setvbuf(stdout,NULL,_IOLBF,0);
  printf("%.3g tries on average for each address\n",average);

  sigset_t ctrl_c; sigemptyset(&ctrl_c); sigaddset(&ctrl_c,SIGINT);
  sigprocmask(SIG_BLOCK,&ctrl_c,NULL);                     // before CUDA starts its threads
  CHECK(cudaSetDeviceFlags(cudaDeviceScheduleBlockingSync));
  self_test();
  Search search(code+key,range);

  const bool screen=isatty(1);
  const char *clear=screen?"\r\033[K":"";
  const auto began=std::chrono::steady_clock::now();
  const u64 base=start/WORK*WORK;
  u64 found=0,go_on=start;
  auto stop=[&]{ return found>=count||interrupted(); };
  for(u64 next=base;!stop();){
    for(u64 n:search.launch(next,BLOCKS)){
      if(n<start) continue;
      if(stop()) break;
      const string digest=blake3(with_number(code+key,n)), address=to_base58(digest);
      const u64 top=first8(digest);
      bool fits=false; for(size_t i=0;i<range.size();i+=2) fits|=range[i]<=top&&top<=range[i+1];
      if(!fits) die("%sERROR: the card is wrong about number %llu. Do not use it.",clear,n);
      if(std::none_of(words.begin(),words.end(),[&](const string &w){ return address.compare(0,w.size(),w)==0; }))
        continue;                                          // only the first 8 bytes fit
      printf("%s%s  number %llu\n",clear,address.c_str(),n);
      std::ofstream file(address+".params",std::ios::binary);
      if(!(file<<with_number(key,n)<<std::flush)) die("Cannot write %s.params in this folder.",address.c_str());
      found++; go_on=n+1;
    }
    if(stop()) break;
    go_on=next+=LAUNCH;
    if(screen){
      const double seconds=std::chrono::duration<double>(std::chrono::steady_clock::now()-began).count();
      const double rate=(next-base)/seconds;
      // Below 80 characters even after days: a line that wraps cannot be cleared.
      printf("%s%.1f billion/s, %.1f minutes (average %.1f), --start %llu ",clear,rate/1e9,seconds/60,average/rate/60,go_on);
      fflush(stdout);
    }
  }
  printf("\n%llu found. To go on from here, add: --start %llu\n",found,go_on);
  return found<count;
}
