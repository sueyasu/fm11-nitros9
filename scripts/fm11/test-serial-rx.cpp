// Execute the assembled SCF driver with fm11-emulator's standalone 6x09
// CPU. Only the OS-9 F$IRQ/F$Sleep/F$Send services and UART are mocked.
// This checks the real assembly (including unsigned indexing), not a
// second implementation of the ring buffer.
#include "Six09Core.h"
#include "Usart8251.h"
#include "Fm11SerialClock.h"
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
#include <vector>
using namespace fm11;

struct Bus : Six09Bus {
    std::array<uint8_t,65536> ram{};
    std::deque<uint8_t> rx, tx;
    bool txReady=true, txEmpty=true, dsr=true;
    Usart8251 uart; // real control-word parser, mocked byte transfers below
    std::vector<uint8_t> controlWrites;
    uint8_t errors=0, mask=0, command=0;
    unsigned reads=0;
    uint8_t read(uint16_t a) override {
        if(a==0xfd07) return (txReady?1:0)|(rx.empty()?0:2)|(txEmpty?4:0)|(dsr?0x80:0)|errors;
        if(a==0xfd06) {
            assert(!rx.empty());
            auto v=rx.front(); rx.pop_front(); ++reads; return v;
        }
        return ram[a];
    }
    void write(uint16_t a,uint8_t v) override {
        if(a==0xfd02) mask=v;
        else if(a==0xfd06) { assert(txReady); tx.push_back(v); txReady=txEmpty=false; }
        else if(a==0xfd07) {
            controlWrites.push_back(v); uart.writeCommand(v);
            command=v; if(v&0x10)errors=0;
        }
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
    bool rejectInstall=false, controlInterrupt=false;
    unsigned controlSleeps=0;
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
        bus.ram[statics+s("V.XON")]=0x11;
        bus.ram[statics+s("V.XOFF")]=0x13;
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
                    if(r.x!=0) {
                        assert(r.x==s("ControlTicks") && v("V.CtrlBusy")==1 && !(bus.mask&2) && !(r.cc&0x50));
                        assert((bus.uart.command()&8) || !bus.uart.dtr());
                        ++controlSleeps;
                        if(controlInterrupt) { r.cc|=1; r.b=s("E$PrcAbt"); }
                        cpu.setRegisters(r);
                        continue;
                    }
                    const bool writer=v("V.TxWait")==7;
                    assert(r.x==0 && !(r.cc&0x50));
                    assert(writer ? ((bus.mask&2) || v("V.TxPaused")) : v("V.RxWait")==7);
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
                            if(input==-6) { bus.errors=0x08; bus.rx.push_back(0xff); }
                            if(input>=0)bus.rx.push_back(input);
                            assert(!(call("SerialIRQService",0,0x7800).cc&1));
                            if(bus.txReady && writer && signal())assert(!(bus.mask&2));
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
    void getCom(unsigned expected) {
        auto r=call("GStt",s("SS.ComSt"));
        const unsigned addr=regs+s("R$Y");
        assert(!(r.cc&1) && (unsigned(bus.ram[addr])*256+bus.ram[addr+1])==expected);
        assert(bus.ram[regs+s("R$B")]==(bus.dsr?0:0x40));
    }
    Six09Registers setCom(unsigned value) {
        bus.word(regs+s("R$Y"),value);
        return call("SStt",s("SS.ComSt"));
    }
    void testComSt() {
        assert(bus.controlWrites==std::vector<uint8_t>({0,0,0,0x40,0x4e,0x37}));
        getCom(0x000f);
        bus.dsr=false; getCom(0x000f); bus.dsr=true;
        // Legacy stock descriptors never selected 9600 itself.
        bus.word(path+s("PD.PAR"),0x0006);
        assert(!(call("SStt",s("SS.Open")).cc&1));
        assert(bus.ram[path+s("PD.BAU")]==0x0f);
        // Actual 8251 mode and external oscillator, all valid formats.
        unsigned current=0x000f;
        irq(0xa6); // software-buffered input survives mode changes
        for(unsigned par:{0u,0x20u,0x60u})
            for(unsigned size:{0u,0x20u})
                for(unsigned stop:{0u,0x10u})
                    for(unsigned div:{0x0eu,0x0fu}) {
                        unsigned value=par*256+size+stop+div;
                        unsigned mode=(par==0?0:par==0x20?0x10:0x30) |
                            (size?8:12) | (stop?0xc0:0x40) | (div==0xe?3:2);
                        auto before=bus.controlWrites.size();
                        assert(!(setCom(value).cc&1));
                        if(value!=current) {
                            assert(bus.controlWrites.size()==before+6);
                            const std::vector<uint8_t> seq={0,0,0,0x40,uint8_t(mode),0x37};
                            assert(std::equal(seq.begin(),seq.end(),bus.controlWrites.begin()+before));
                        }
                        assert(bus.uart.mode()==mode && bus.uart.command()==0x27);
                        for(unsigned dip:{0u,1u,2u,3u,4u,5u,8u,9u}) {
                            bus.uart.setExternalClockHz(Fm11SerialClock::asyncClockHz(dip));
                            assert(bus.uart.baudRate()==Fm11SerialClock::asyncLineBaud(dip,mode));
                        }
                        getCom(value);
                        current=value;
                        assert(bus.mask==0x34 && bus.ram[s("FM11_IRQ_SHADOW")]==0x34);
                    }
        auto before=bus.controlWrites.size();
        // Idempotent on ordinary SS.Opt; invalid requests never reset.
        bus.txEmpty=false;
        assert(!(setCom(current).cc&1));
        auto r=setCom(0x000f); assert((r.cc&1) && r.b==s("E$DevBsy"));
        bus.txEmpty=true;
        for(unsigned invalid:{0x0000u,0x0006u,0x0007u,0x0008u,0x000du,0x004fu,0x008fu,
                              0xa00fu,0xe00fu,0x010fu,0x800fu}) {
            r=setCom(invalid);
            assert((r.cc&1) && r.b==s("E$IllArg"));
        }
        bus.rx.push_back(0x55);
        r=setCom(0x000f); assert((r.cc&1) && r.b==s("E$DevBsy"));
        assert(bus.rx.size()==1);
        bus.rx.clear();
        for(const char* waiter:{"V.RxWait","V.TxWait"}) {
            v(waiter)=7;
            r=setCom(0x000f); assert((r.cc&1) && r.b==s("E$DevBsy"));
            v(waiter)=0;
        }
        assert(bus.controlWrites.size()==before && bus.mask==0x34);
        getCom(current);
        assert(!(setCom(0x000f).cc&1)); getCom(0x000f);
        read(0xa6); ready(0);
        assert(bus.uart.mode()==0x4e);
    }
    void readError(unsigned bits) {
        auto r=call("Read");
        assert((r.cc&1) && r.b==s("E$Read"));
        assert(bus.ram[path+s("PD.ERR")]==bits && v("V.ERR")==0);
    }
    void testFlowAndModem() {
        // Default remains transparent for XON/XOFF.
        irq(0x11); irq(0x13); read(0x11); read(0x13);
        bus.txReady=bus.txEmpty=true;
        assert(!(setCom(0x020f).cc&1)); getCom(0x020f);
        for(unsigned i=0;i<191;++i)irq(0x61);
        assert(bus.uart.rts());
        irq(0x61); assert(!bus.uart.rts());
        // Error reset must not raise RTS while above high water.
        bus.errors=0x28; irq(0xff); readError(3);
        assert(!bus.uart.rts() && bus.uart.dtr());
        for(unsigned i=0;i<63;++i)read(0x61);
        assert(!bus.uart.rts());
        read(0x61); assert(bus.uart.rts());
        for(unsigned i=0;i<128;++i)read(0x61);
        ready(0);
        // XOFF prevents a spinning TX-ready interrupt while waiting.
        assert(!(setCom(0x040f).cc&1));
        irq(0x13); assert(v("V.TxPaused")==1 && !(bus.mask&2));
        const auto oldTx=bus.tx.size();
        sleepInput={0x11};
        auto r=call("Write",0x44);
        assert(!(r.cc&1) && bus.tx.size()==oldTx+1 && bus.tx.back()==0x44);
        assert(!v("V.TxPaused") && !(bus.mask&2)); ready(0);
        // Stop a writer, abort it without leaving TX gate on.
        irq(0x13); sleepInput={3};
        r=call("Write",0x45);
        assert((r.cc&1) && r.b==s("S$Intrpt") && !(bus.mask&2));
        signal()=0; irq(0x11); ready(0);
        // RX software flow: outgoing XOFF exactly once, XON at low water.
        bus.txReady=bus.txEmpty=true;
        assert(!(setCom(0x080f).cc&1));
        auto before=bus.tx.size();
        for(unsigned i=0;i<192;++i)irq(0x62);
        assert(bus.tx.size()==before+1 && bus.tx.back()==0x13);
        assert(v("V.RxSent")==1 && !(bus.mask&2));
        for(unsigned i=0;i<64;++i)read(0x62);
        assert((bus.mask&2) && bus.tx.size()==before+1);
        // A pending resume wins over payload TX and survives TX busy.
        bus.txReady=true;
        assert(!(call("SerialIRQService").cc&1) && bus.tx.back()==0x11);
        assert(bus.tx.size()==before+2 && !v("V.RxSent") && !(bus.mask&2));
        for(unsigned i=0;i<128;++i)read(0x62);
        ready(0);
        // Mode changes during an outstanding XOFF are rejected; disabling
        // software flow with unchanged framing sends the matching XON.
        bus.txReady=bus.txEmpty=true;
        for(unsigned i=0;i<192;++i)irq(0x63);
        assert(bus.tx.back()==0x13);
        r=setCom(0x080e); assert((r.cc&1) && r.b==s("E$DevBsy"));
        assert(!(setCom(0x000f).cc&1) && (bus.mask&2));
        bus.txReady=true; assert(!(call("SerialIRQService").cc&1));
        assert(bus.tx.back()==0x11 && !(bus.mask&2));
        for(unsigned i=0;i<192;++i)read(0x63);
        ready(0);
        // Timed commands never run in the system process and restore
        // command bits even when F$Sleep is interrupted.
        bus.txReady=bus.txEmpty=true;
        for(const char* action:{"SS.Break","SS.HngUp"}) {
            auto n=bus.controlWrites.size();
            r=call("SStt",s(action));
            assert(!(r.cc&1) && bus.controlWrites.size()==n+2);
            assert(bus.controlWrites[n]==(std::string(action)=="SS.Break"?0x2f:0x25));
            assert(bus.uart.command()==0x27 && v("V.CtrlBusy")==0);
            controlInterrupt=true;
            r=call("SStt",s(action));
            assert((r.cc&1) && r.b==s("E$PrcAbt") && bus.uart.command()==0x27);
            controlInterrupt=false;
        }
        assert(controlSleeps==4);
        bus.txEmpty=false;
        r=call("SStt",s("SS.Break")); assert((r.cc&1) && r.b==s("E$DevBsy"));
        bus.txReady=bus.txEmpty=true;
        assert(bus.mask==0x34 && bus.ram[s("FM11_IRQ_SHADOW")]==0x34);
        bus.tx.clear(); sleeps=sends=0;
    }
    void run() {
        // First attach cannot truncate data from another attachment.
        bus.txEmpty=false;
        auto r=call("Init");
        assert((r.cc&1) && r.b==s("E$DevBsy") && bus.controlWrites.empty() && !installed);
        bus.txEmpty=true;
        rejectInstall=true;
        r=call("Init");
        assert((r.cc&1) && r.b==s("E$Poll") && bus.mask==0x30 && installed==0);
        rejectInstall=false;
        assert(!(call("Init").cc&1) && bus.mask==0x34 && installed==1);
        assert(bus.uart.mode()==0x4e && bus.uart.command()==0x27);
        testComSt();
        testFlowAndModem();
        assert(call("SerialIRQService").cc&1); // TXRDY only, not ours
        // Clock reinitialization must not permanently disable reception.
        bus.ram[s("FM11_IRQ_SHADOW")]=bus.mask=0x10;
        ready(0); assert(bus.mask==0x14);
        for(unsigned i=0;i<256;++i)irq(i);
        ready(255); // full 256, saturated at byte-sized SS.Ready
        irq(0xaa);  // full: acknowledge then drop newest
        readError(4);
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
        assert(bus.command==0x37 && bus.errors==0);
        auto er=call("GStt",s("SS.Ready")); assert((er.cc&1) && er.b==s("E$Read"));
        readError(7); ready(0);
        // An error alone wakes a blocked reader.
        sleepInput={-6}; readError(1); ready(0);
        sleeps=0; sends=0;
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
        bus.rx.clear(); bus.txEmpty=true; bus.txReady=true;
        assert(!(call("Init").cc&1) && installed==1);
        assert(bus.uart.mode()==0x4e); getCom(0x000f);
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
