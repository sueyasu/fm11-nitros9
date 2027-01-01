// Execute the editor's actual assembled key reader on the 6x09 core.
// Only user-state OS-9 I$Read, I$GetStt and F$Sleep are mocked.
#include "Six09Core.h"
#include <array>
#include <cassert>
#include <cstdint>
#include <deque>
#include <fstream>
#include <iostream>
#include <map>
#include <string>
using namespace fm11;
struct Bus : Six09Bus {
    std::array<uint8_t,65536> ram{};
    uint8_t read(uint16_t a) override{return ram[a];}
    void write(uint16_t a,uint8_t v) override{ram[a]=v;}
    void word(unsigned a,unsigned v){ram[a]=v>>8;ram[a+1]=v;}
};
struct Test {
    static constexpr unsigned base=0x2000, buf=0x6a00, stack=0x7000, ret=0x1000;
    Bus bus;
    Six09Core cpu;
    std::map<std::string,unsigned> sym;
    std::deque<int> input;
    unsigned md, sleeps=0, reads=0;
    bool readError=false, readyError=false, sleepError=false, optionsError=false;
    unsigned eofChar=0x1b, deviceType=0;
    bool actualEof=false;
    Test(const char* bin,const char* symbols,bool native):
        cpu(bus,native?Six09Model::HD6309:Six09Model::MC6809),md(native?1:0) {
        std::ifstream mod(bin,std::ios::binary), syms(symbols);
        assert(mod && syms);
        unsigned addr=base;
        for(char b;mod.get(b);)bus.ram[addr++]=uint8_t(b);
        for(std::string name,kind,value;syms>>name>>kind>>value;)
            if(!value.empty() && value[0]=='$')sym[name]=std::stoul(value.substr(1),nullptr,16);
    }
    unsigned s(const char* name){return sym.at(name);}
    Six09Registers call(){
        Six09Registers r{};
        r.pc=base+s("FMKeyRead");r.s=stack;r.x=buf;r.b=0x5b;r.u=0x6800;r.md=md;
        bus.word(stack,ret);
        cpu.setRegisters(r);
        sleeps=reads=0;
        for(unsigned n=0;n<10000;++n){
            r=cpu.registers();
            if(r.pc==ret){
                assert(r.s==stack+2 && r.x==buf && r.u==0x6800);
                if(!(r.cc&1))assert(r.y==1 && r.b==0x5b);
                return r;
            }
            if(bus.ram[r.pc]==0x10 && bus.ram[r.pc+1]==0x3f){
                const unsigned service=bus.ram[r.pc+2];
                r.pc+=3;r.cc&=~1;
                if(service==s("I$Read")){
                    assert(r.a==0 && r.y==1 && r.x==buf);
                    ++reads;
                    if(readError || input.empty()){
                        r.cc|=1;r.b=s("E$Read");
                    }else if(actualEof){
                        r.cc|=1;r.b=s("E$EOF");r.y=0;
                    }else{
                        assert(input.front()>=0);
                        const unsigned ch=input.front();input.pop_front();
                        // Match SCF BeginRawRead: the first nonzero EOF
                        // character is consumed but not copied to user memory.
                        if(deviceType==s("DT.SCF") && ch!=0 && ch==eofChar){
                            r.cc|=1;r.b=s("E$EOF");r.y=0;
                        }else{
                            bus.ram[buf]=ch;r.y=1;
                        }
                    }
                }else if(service==s("I$GetStt")){
                    assert(r.a==0);
                    if(r.b==s("SS.Opt")){
                        if(optionsError){r.cc|=1;r.b=s("E$UnkSvc");}
                        else{
                            for(unsigned n=0;n<32;++n)bus.ram[r.x+n]=0;
                            bus.ram[r.x]=deviceType;
                            bus.ram[r.x+s("PD.EOF")-s("PD.OPT")]=eofChar;
                        }
                    }else{
                        assert(r.b==s("SS.Ready"));
                        if(readyError){r.cc|=1;r.b=s("E$Read");}
                        else if(input.empty() || input.front()==-1){r.cc|=1;r.b=s("E$NotRdy");}
                        else r.b=1;
                    }
                }else if(service==s("F$Sleep")){
                    assert(r.x==2);++sleeps;
                    if(sleepError){r.cc|=1;r.b=s("E$PrcAbt");}
                    if(!input.empty() && input.front()==-1)input.pop_front();
                }else assert(false);
                cpu.setRegisters(r);
            }else cpu.step();
        }
        assert(false && "key reader did not return");
        return r;
    }
    void key(std::initializer_list<int> bytes,unsigned result,unsigned wait=0){
        input=bytes;
        auto r=call();
        assert(!(r.cc&1) && bus.ram[buf]==result && sleeps==wait && input.empty());
    }
    void sequence(const std::string& text,unsigned result){
        input={0x1b};
        for(unsigned char c:text)input.push_back(c);
        auto r=call();
        assert(!(r.cc&1) && bus.ram[buf]==result && input.empty() && sleeps==0);
    }
    void dispatch(unsigned key,const char* target){
        Six09Registers r{};
        r.pc=base+s("_redo");r.s=stack;r.u=0x6800;r.dp=0x68;r.md=md;
        bus.ram[r.u+s("key")]=key;
        bus.ram[r.u+s("edited")]=0;
        // _navigate pushes A,B,X,Y; allow F10's clean return.
        bus.word(stack+6,ret);
        cpu.setRegisters(r);
        const unsigned expected=target?base+s(target):ret;
        for(unsigned n=0;n<250;++n){
            r=cpu.registers();
            if(r.pc==expected)return;
            assert(!(bus.ram[r.pc]==0x10 && bus.ram[r.pc+1]==0x3f));
            cpu.step();
        }
        assert(false && "MinTED dispatch did not reach expected action");
    }
    void run(bool ded){
        for(unsigned c:{0x00u,0x08u,0x0du,0x10u,0x0eu,0x11u,0x13u,0x7fu,0x80u,0x81u,0x82u,0x83u,0x41u,0xffu}){
            key({int(c)},c);
            assert(reads==1);
        }
        for(const auto& kv:std::map<std::string,unsigned>{
            {"[A",0x80},{"[B",0x81},{"[D",0x82},{"[C",0x83},
            {"OA",0x80},{"OB",0x81},{"OD",0x82},{"OC",0x83},
            {"[H",0x10},{"[F",0x11},{"OH",0x10},{"OF",0x11},
            {"[1~",0x10},{"[4~",0x11},{"[7~",0x10},{"[8~",0x11},
            {"[3~",0x7f},{"[5~",0x1c},{"[6~",0x1a},
            {"[1;2A",0x1c},{"[1;2B",0x1a},{"[1;2D",0x18},{"[1;2C",0x19},
            {"[1;5D",0x10},{"[1;5C",0x11},{"OP",0x84},{"OQ",0x85},
            {"[11~",0x84},{"[12~",0x85},{"[21~",0x86},{"[[A",0x84},{"[[B",0x85},
            {"[15~",0},{"[1234567~",0},{"[1;3C",0}
        })sequence(kv.first,kv.second);
        // Slow serial input and ESC-only / incomplete sequence timeout.
        key({0x1b,-1,'[',-1,-1,'A'},0x80,3);
        key({0x1b},0,4);
        key({0x1b,'[','1',';'},0,4);
        key({0x1b,'x'},'x');
        key({0x1b,'[',0x0d},0x0d);
        input={0x1b,'[','A','z'};
        assert(!(call().cc&1) && bus.ram[buf]==0x80 && input.size()==1);
        assert(!(call().cc&1) && bus.ram[buf]=='z' && input.empty());
        input={0x1b};readyError=true;
        auto r=call();assert((r.cc&1) && r.b==s("E$Read"));
        readyError=false;input={0x1b};sleepError=true;
        r=call();assert((r.cc&1) && r.b==s("E$PrcAbt"));
        sleepError=false;input={'a'};readError=true;
        r=call();assert((r.cc&1) && r.b==s("E$Read"));
        readError=false;
        // Plain ESC when the user explicitly disables the EOF option.
        eofChar=0;sequence("[A",0x80);sequence("[6~",0x1a);
        // A different SCF EOF character remains a real EOF.
        eofChar=0x04;input={4};r=call();assert((r.cc&1) && r.b==s("E$EOF"));
        sequence("[C",0x83);
        // Genuine RBF EOF and failure to query options must not be
        // reinterpreted as ANSI input.
        deviceType=s("DT.RBF");actualEof=true;input={'x'};
        r=call();assert((r.cc&1) && r.b==s("E$EOF"));
        actualEof=false;deviceType=s("DT.SCF");eofChar=0x1b;
        optionsError=true;input={0x1b};
        r=call();assert((r.cc&1) && r.b==s("E$EOF"));
        optionsError=false;
        if(ded){
            // dEd table must preserve existing N/P commands, with Ctrl-N/P
            // independently bound to the next/previous sector.
            std::map<unsigned,unsigned> commands;
            for(unsigned a=base+s("commands");bus.ram[a];a+=3)
                commands[bus.ram[a]]=unsigned(bus.ram[a+1])*256+bus.ram[a+2];
            assert(commands.at(0x10)==s("prevsec") && commands.at(0x0e)==s("nxtsec"));
            assert(commands.at('p')==s("push") && commands.at('n')==s("next"));
        }else{
            for(const auto& kv:std::map<unsigned,const char*>{
                {0x80,"_up"},{0x81,"_down"},{0x82,"_left"},{0x83,"_right"},
                {0x1c,"_pageup"},{0x1a,"_pagedown"},{0x10,"_dohome"},
                {0x11,"_doend"},{0x08,"_backspace"},{0x84,"_help"},
                {0x85,"_save"},{0x06,"_save"},{0x13,"_save"},{0x86,nullptr}
            })dispatch(kv.first,kv.second);
        }
    }
};
int main(int argc,char** argv){
    assert(argc==5);
    Test t(argv[1],argv[2],std::string(argv[3])=="6309");
    t.run(std::string(argv[4])=="ded");
    std::cout<<"PASS: "<<argv[4]<<" editor keys, "<<argv[3]<<"\n";
}
