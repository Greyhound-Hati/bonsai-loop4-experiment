#include <array>
#include <cmath>
#include <cstdint>
#include <cassert>
#include <iostream>
#define LLAMA_MAX_LAYERS 512
#include "loop_plan.inc"
using namespace bonsai_lab;
int main() {
    assert(parse("").count == 0);
    auto p = parse("28:31:R:1,0.125:0");
    assert(p.count == 68);
    int rec=0, att=0;
    for (unsigned i=0;i<p.count;++i) {
        unsigned expect=i<32?i:i<36?i-4:i-4;
        assert(p.visits[i].physical==expect);
        assert(p.visits[i].strength==(i>=32&&i<36?0.125f:1.0f));
        if (p.visits[i].physical%4==3) ++att; else ++rec;
    }
    assert(rec==51&&att==17);
    p=parse("0:0:R:1,0:0;10:10:R:1,0.125,0.0625:0;63:63:E:0.5,0.5:0.25");
    assert(p.count==68&&p.visits[0].physical==0&&p.visits[1].physical==0);
    assert(p.visits[67].physical==63&&p.visits[67].final_pass&&p.visits[67].euler);
    assert(p.visits[67].contrast==0.25f);
    p=parse("30:33:E:0.333333333,0.333333333,0.333333333:0");
    assert(p.count==72&&p.visits[41].physical==33&&p.visits[41].final_pass);
    std::string eight="0:63:R:1,1,1,1,1,1,1,1:0";
    assert(parse(eight).count==512);
    for(auto invalid:{"0:63:R:1,1,1,1,1,1,1,1,1:0","10:9:R:1,0:0","1:2:R:0,1:0","1:2:R:1,NaN:0","1:2:R:1,inf:0","1:2:R:1,1.1:0","1:2:R:1,0:0;2:3:R:1,0:0","64:64:R:1,0:0","1:2:R:1:0","1:2:R:1,0:0;","1:2:R:1,0x1:0"}) {
        bool failed=false;try{parse(invalid);}catch(const std::invalid_argument&){failed=true;} assert(failed);
    }
    assert(graph_budget(1000,0)==1000&&graph_budget(1000,68)>1000);
    bool overflow=false;try{graph_budget(UINT32_MAX,512);}catch(const std::overflow_error&){overflow=true;}assert(overflow);
    std::cout << "C++ plan assertions passed\n";
}
