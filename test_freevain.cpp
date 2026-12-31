// SPDX-License-Identifier: GPL-3.0-or-later
// Run with: make test (needs the card). It runs ./freevain and compares what it
// prints with values from the official BLAKE3.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <map>
#include <string>
#include <sys/wait.h>

using std::string;
typedef std::map<unsigned long long,string> Found;         // number, address

static const string CODE="000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";
static const string KEY="202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f";
static const string LINE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/ test";
static const string BOTH=" --contract "+CODE+" --key "+KEY;
static string program;
static int failed=0;

static void check(bool ok,const string &what){
  printf("%s  %s\n",ok?"ok    ":"FAILED",what.c_str());
  failed+=!ok;
}

static string run(const string &before,const string &args,int &code){
  string out;
  FILE *p=popen((before+program+" "+args+" 2>&1").c_str(),"r");
  for(int c;(c=fgetc(p))!=EOF;) out+=(char)c;
  code=WEXITSTATUS(pclose(p));
  return out;
}

static string contents(const string &name){
  std::ifstream f(name,std::ios::binary);
  return {std::istreambuf_iterator<char>(f),{}};
}

// Searches, and checks the files too.
static Found search(const string &args){
  int code; string out=run("timeout 30 ",args,code);
  Found found;
  for(size_t at=0;(at=out.find("  number ",at))!=out.npos;at++){
    string address=out.substr(out.rfind('\n',at)+1,at-out.rfind('\n',at)-1);
    unsigned long long n=strtoull(&out[at+9],0,10);
    found[n]=address;
    string want; for(char c=32;c<64;c++) want+=c;
    for(int i=0;i<8;i++) want+=(char)(n>>8*i);
    if(contents(address+".params")!=want) check(false,"the 40 bytes in "+address+".params");
  }
  if(code) check(false,args+"\n"+out);
  return found;
}

static void refused(const string &args,const string &why){
  int code; string out=run("",args,code);
  check(code==1&&out.find(why)!=out.npos,"refuses: "+(args.find(BOTH)!=args.npos?args.substr(0,args.find(BOTH)):args.substr(0,30)+"... ("+why+")"));
}

int main(){
  namespace fs=std::filesystem;
  program=fs::absolute("freevain");
  char folder[]="/tmp/freevain-test-XXXXXX";
  if(!mkdtemp(folder)) return 1;
  fs::current_path(folder);
  std::ofstream("key.pub")<<LINE<<"\n";
  std::ofstream("contract.wasm",std::ios::binary)<<string("\0asm rest",9);
  std::ofstream("packaged",std::ios::binary)<<string(8,'\0')+string(32,'h')+string("\0asm rest",9);

  Found cat=search("Cat --count 35"+BOTH);
  string numbers; for(auto &f:cat) numbers+=std::to_string(f.first)+" ";
  check(numbers=="3097 11404 11937 12796 14802 22755 24969 37600 41431 60820 61297 78437 84190 85200 86586 86770 "
    "93663 94081 96687 109635 181132 186983 191885 215462 226261 227607 233182 257851 268344 268644 285003 318361 "
    "374391 387918 391833 ","finds every match and no other");
  // Each search below also gives the contract and the key in another form.
  check(search("fros --exact --start 21474831480 --contract 1thX6LZfHDZZKUs92febYZhYRcXddmzfzF2NvTkPNE --key '"+LINE+"'")
    ==Found{{21605169734,"frosPSfqsGNtHsiEe8D4zPgYAvwZDBi3P97ELC65TyF"}},"goes over a border of 32 bits");
  check(search("mineral --start 2050604000000 --key key.pub --contract "+CODE)
    ==Found{{2050604924213,"miNERaLvxcijQBdjzYcgK1CdFjebQesSEng3rmg3Mpk"}},"mineral");
  check(search("H17f --start 81985529216486895 --key 3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr --contract "+CODE)
    ==Found{{81985529216486895,"H17fMjqRxhWs7rq1dsZh46t2i23GhPs1zuUrNquccYVp"}},"a very high number, and a word with 1");
  for(string file:{"contract.wasm","packaged"}) check(search("cat --contract "+file+" --key "+KEY)
    ==Found{{1590,"Cat7ZHaC6Ty6BLrkLNsAwfpbCBUJY1HW9FVxv1whxYRW"}},"a contract file: "+file);

  int code; string out=run("timeout -s INT 2 ","zzzzzzzzzz --start 5000"+BOTH,code);   // 124 is from timeout
  size_t at=out.find("0 found. To go on from here, add: --start ");
  check(code==124&&at!=out.npos&&(strtoull(&out[at+42],0,10)-4096)%(1ull<<31)==0,
    "Ctrl-C says where to go on");

  for(string word:{"a0b","aOb --exact","mineral --exact","a_b"}) refused(word+BOTH,"cannot be in an address");
  refused("1ab"+BOTH,"not start with 1");
  for(string word:{"ab","abcdefghijk","''"}) refused(word+BOTH,"3 to 10 characters");
  refused("Cat --contract "+CODE+" --key '-----BEGIN OPENSSH PRIVATE KEY-----'","SECRET");
  for(string key:{"'"+LINE.substr(0,40)+"'",string("''"),KEY.substr(1),"z"+KEY.substr(1),string("no-such.pub")})
    refused("Cat --key "+key+" --contract "+CODE,"not an ssh-ed25519 public key");
  refused("Cat --contract no-such.wasm --key "+KEY,"not a .wasm file or a code hash");
  refused("Cat --contract . --key "+KEY,"cannot be read");
  refused("Cat --start -1"+BOTH,"--start must be");
  refused("Cat --count 2x"+BOTH,"--count must be");

  fs::current_path("/");
  fs::remove_all(folder);
  printf(failed?"%d FAILED\n":"All tests passed\n",failed);
  return failed!=0;
}
