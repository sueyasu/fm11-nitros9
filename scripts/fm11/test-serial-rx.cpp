// Execute the assembled SCF driver with fm11-emulator's standalone 6x09
// CPU. Only the OS-9 F$IRQ/F$Sleep/F$Send services and UART are mocked.
// This checks the real assembly (including unsigned indexing), not a
// second implementation of the ring buffer.
#include "Six09Core.h"
#include <array>
#include <cassert>
#include <cstdint>
#include <deque>
#include <fstream>
#include <iostream>
#include <iterator>
#include <map>
#include <stdexcept>
#include <string>
using namespace fm11;

struct Bus : Six09Bus {
    std::array<uint8_t,65536> ram{};
    std::deque<uint8_t> rx, tx;
    bool txReady=true;
    uint8_t errors=0, mask=0, command=0;
    unsigned reads=0;
    uint8_t read(uint16_t a) override {
        if(a==0xfd07) return (txReady?1:0)|(rx.empty()?0:2)|errors;
        if(a==0xfd06) {
            assert(!rx.empty());
            auto v=rx.front(); rx.pop_front(); ++reads; return v;
        }
        return ram[a];
    }
    void write(uint16_t a,uint8_t v) override {
        if(a==0xfd02) mask=v;
        else if(a==0xfd06) { assert(txReady); tx.push_back(v); txReady=false; }
        else if(a==0xfd07) { command=v; if(v&0x10)errors=0; }
        else ram[a]=v;
    }
    void word(unsigned a,unsigned v) { ram[a]=v>>8; ram[a+1]=v; }
};

struct Test {
    static constexpr unsigned base=0x2000, statics=0x4000, proc=0x5000,
        path=0x5200, regs=0x5300, ret=0x1000;
    Bus bus;
    Six09Core cpu;
    std::map<std::string,unsigned> sym;
    unsigned installed=0, sleeps=0, sends=0, lastSignal=0;
    bool rejectInstall=false;
    std::deque<int> sleepInput; // -1: unrelated wake; -2: TX ready; -3: signal; -4: sleep error; -5: RX+TX; >=0: RX byte
    unsigned md;

    Test(const char* bin,const char* symbols,bool native)
        :cpu(bus,native?Six09Model::HD6309:Six09Model::MC6809),md(native?1:0) {
        std::ifstream mod(bin,std::ios::binary), syms(symbols);
        assert(mod && syms);
        unsigned addr=base;
        for(char b;mod.get(b);) bus.ram[addr++]=uint8_t(b);
        for(std::string name,kind,value;syms>>name>>kind>>value;)
            if(!value.empty() && value[0]=='$')
                sym[name]=std::stoul(value.substr(1),nullptr,16);
        bus.word(statics+s("V.PORT"),0xfd06);
        bus.word(s("D.Proc"),proc);
        bus.ram[proc+s("P$ID")]=7;
        bus.ram[statics+s("V.INTR")]=3;
        bus.ram[statics+s("V.QUIT")]=5;
        bus.word(path+s("PD.RGS"),regs);
        bus.ram[s("FM11_IRQ_SHADOW")]=bus.mask=0x30; // PTM + FDD
    }
    unsigned s(const char* name) const { return sym.at(name); }
    uint8_t& v(const char* name) { return bus.ram[statics+s(name)]; }
    uint8_t& signal() { return bus.ram[proc+s("P$Signal")]; }
    Six09Registers call(const char* label,unsigned a=0,unsigned stack=0x7000) {
        Six09Registers r{};
        r.pc=base+s(label); r.s=stack; r.u=statics; r.y=path; r.a=a; r.md=md;
        bus.word(stack,ret);
        cpu.setRegisters(r);
        for(unsigned n=0;n<2000;++n) {
            r=cpu.registers();
            if(r.pc==ret) {
                assert(r.s==stack+2 && r.u==statics && r.dp==0);
                assert((r.cc&0x50)==0); // caller's masks restored
                return r;
            }
            if(bus.ram[r.pc]==0x10 && bus.ram[r.pc+1]==0x3f) {
                const auto service=bus.ram[r.pc+2];
                r.pc+=3; r.cc&=~1;
                if(service==s("F$IRQ")) {
                    if(r.x) {
                        assert(r.d()==0xfd03 && r.y==base+s("SerialIRQService"));
                        assert(bus.ram[r.x]==0 && bus.ram[r.x+1]==0x80);
                        assert((bus.mask&6)==0);
                        if(rejectInstall) { r.cc|=1; r.b=s("E$Poll"); }
                        else ++installed;
                    } else {
                        assert(installed==1 && (bus.mask&6)==0);
                        --installed;
                    }
                } else if(service==s("F$Send")) {
                    assert(r.a==7 && v("V.RxWait")==0 && v("V.TxWait")==0);
                    assert(!(bus.mask&2));
                    ++sends; lastSignal=r.b; signal()=r.b;
                } else if(service==s("F$Sleep")) {
                    const bool writer=v("V.TxWait")==7;
                    assert(r.x==0 && !(r.cc&0x50));
                    assert(writer ? (bus.mask&2) : v("V.RxWait")==7);
                    ++sleeps;
                    do {
                        assert(!sleepInput.empty());
                        const auto input=sleepInput.front(); sleepInput.pop_front();
                        if(input==-1)signal()=1;
                        else if(input==-3)signal()=s("S$Intrpt");
                        else if(input==-4) { r.cc|=1; r.b=s("E$PrcAbt"); break; }
                        else {
                            if(input==-2 || input==-5)bus.txReady=true;
                            if(input==-5)bus.rx.push_back(0x96);
                            if(input>=0)bus.rx.push_back(input);
                            assert(!(call("SerialIRQService",0,0x7800).cc&1));
                            if(bus.txReady && writer)assert(!(bus.mask&2));
                        }
                    } while(!signal());
                    // Model pending wake consumption or a sleep queue wake.
                    if(signal()==1)signal()=0;
                } else throw std::runtime_error("unexpected OS-9 service");
                cpu.setRegisters(r);
            } else {
                auto st=cpu.step();
                assert(st.wait==Six09Wait::Running);
            }
        }
        throw std::runtime_error("routine did not return");
    }
    void irq(uint8_t byte) {
        bus.rx.push_back(byte);
        assert(!(call("SerialIRQService").cc&1) && bus.rx.empty());
    }
    void ready(unsigned count) {
        auto r=call("GStt",s("SS.Ready"));
        if(!count)assert((r.cc&1) && r.b==s("E$NotRdy"));
        else assert(!(r.cc&1) && bus.ram[regs+s("R$B")]==count);
    }
    void read(uint8_t expected) {
        const auto reads=bus.reads;
        auto r=call("Read");
        assert(!(r.cc&1) && r.a==expected && bus.reads==reads);
    }
    void run() {
        rejectInstall=true;
        auto r=call("Init");
        assert((r.cc&1) && r.b==s("E$Poll") && bus.mask==0x30 && installed==0);
        rejectInstall=false;
        assert(!(call("Init").cc&1) && bus.mask==0x34 && installed==1);
        assert(call("SerialIRQService").cc&1); // TXRDY only, not ours
        // Clock reinitialization must not permanently disable reception.
        bus.ram[s("FM11_IRQ_SHADOW")]=bus.mask=0x10;
        ready(0); assert(bus.mask==0x14);
        for(unsigned i=0;i<256;++i)irq(i);
        ready(255); // full 256, saturated at byte-sized SS.Ready
        irq(0xaa);  // full: acknowledge then drop newest
        for(unsigned i=0;i<256;++i)read(i);
        ready(0);
        for(unsigned i=0;i<200;++i)irq(i);
        for(unsigned i=0;i<150;++i)read(i);
        for(unsigned i=0;i<200;++i)irq(255-i);
        ready(250);
        for(unsigned i=150;i<200;++i)read(i);
        for(unsigned i=0;i<200;++i)read(255-i);
        ready(0);
        bus.errors=0x38; irq(0x80);
        assert(bus.command==0x37 && bus.errors==0); ready(0);
        sleepInput={-1,0x80}; // spurious wake, then actual receive
        r=call("Read");
        assert(!(r.cc&1) && r.a==0x80 && sleeps==2 && sends==1 && lastSignal==1);
        assert(v("V.RxWait")==0);
        // Input arrives in the publication-to-SWI2 race; pending signal
        // terminates the blocked read instead of leaving it asleep.
        for(unsigned ch:{3u,5u}) {
            sleepInput={int(ch)}; r=call("Read");
            assert((r.cc&1) && r.b==(ch==3?s("S$Intrpt"):s("S$Abort")));
            assert(v("V.RxWait")==0); signal()=0; ready(0);
        }
        // An externally pending interrupt/abort cannot be lost by sleep.
        signal()=s("S$Intrpt"); const auto before=sleeps; r=call("Read");
        assert((r.cc&1) && r.b==s("S$Intrpt") && sleeps==before);
        signal()=0;
        irq(3); read(3); // control byte with no waiting reader is data
        // Immediate write: no sleep and TXRDY gate remains closed.
        auto oldSleeps=sleeps;
        auto oldSends=sends;
        r=call("Write",0xa5);
        assert(!(r.cc&1) && r.a==0xa5 && bus.tx.back()==0xa5);
        assert(sleeps==oldSleeps && sends==oldSends && bus.mask==0x14);
        // Busy / CTS held: RX continues while a writer sleeps. Unrelated
        // wake must not transmit until TXRDY. Both sources may assert at once.
        sleepInput={-1,0x95,-5};
        r=call("Write",0x5a);
        assert(!(r.cc&1) && bus.tx.size()==2 && bus.tx.back()==0x5a);
        assert(sleeps==oldSleeps+2 && sends==oldSends+1);
        assert(bus.mask==0x14 && v("V.TxWait")==0);
        read(0x95); read(0x96); ready(0);
        // TX-only readiness must wake the writer without RX activity.
        sleepInput={-2}; r=call("Write",0x42);
        assert(!(r.cc&1) && bus.tx.size()==3 && bus.tx.back()==0x42 && bus.mask==0x14);
        for(int event:{3,5,-3,-4}) {
            sleepInput={event}; r=call("Write",0x77);
            assert((r.cc&1) && r.b==(event==5?s("S$Abort"):event==-4?s("E$PrcAbt"):s("S$Intrpt")));
            assert(bus.tx.size()==3 && bus.mask==0x14 && v("V.TxWait")==0);
            signal()=0; ready(0);
        }
        // A stale enabled TX source without a waiter must be closed, not
        // repeatedly claimed. A disabled source must not be claimed at all.
        bus.txReady=true;
        bus.ram[s("FM11_IRQ_SHADOW")]=bus.mask=0x16;
        oldSends=sends;
        assert(!(call("SerialIRQService").cc&1) && bus.mask==0x14);
        assert(sends==oldSends && (call("SerialIRQService").cc&1));
        bus.txReady=false;
        if(s("Level")==2) {
            bus.word(s("D.SysPrc"),proc);
            r=call("Read"); assert((r.cc&1) && r.b==s("E$NotRdy"));
            r=call("Write",0x77); assert((r.cc&1) && r.b==s("E$NotRdy") && bus.mask==0x14);
            bus.word(s("D.SysPrc"),0);
        }
        bus.ram[s("FM11_IRQ_SHADOW")]=bus.mask=0x16;
        v("V.TxWait")=7;
        assert(!(call("Term").cc&1) && !installed && bus.mask==0x10 && v("V.TxWait")==0);
        bus.rx.push_back(0x12);
        assert(call("SerialIRQService").cc&1 && bus.rx.size()==1);
        bus.rx.clear();
        assert(!(call("Init").cc&1) && installed==1);
        ready(0);
        assert(!(call("Term").cc&1) && !installed);
    }
};

int main(int argc,char** argv) {
    if(argc!=4)return 2;
    Test t(argv[1],argv[2],std::string(argv[3])=="6309");
    t.run();
    std::cout<<"PASS: real fm11serial assembly, Level "<<t.s("Level")
             <<" / "<<argv[3]<<"\n";
}
