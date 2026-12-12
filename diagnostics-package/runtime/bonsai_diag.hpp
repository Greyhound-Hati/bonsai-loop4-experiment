#pragma once
// Original, standalone C++17 reference hook. No dependency on upstream headers.
// Route through the existing native logging sink in the final integration if it
// guarantees one intact record per line. Do not mix with model response stdout.
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <string>
#include <cstdint>
#include <cstring>
#include <chrono>

namespace bonsai_diag {
inline int level() noexcept {
    static const int n=[] { const char *p=std::getenv("BONSAI_DIAG_LEVEL");
        return p && p[0]>='0' && p[0]<='4' && p[1]=='\0' ? p[0]-'0' : 1; }();
    return n;
}
inline std::string quote(const char *s) {
    std::string out="\"";
    if (!s) s="";
    size_t n=0;
    for (const unsigned char *p=reinterpret_cast<const unsigned char *>(s); *p && n<1024; ++p, ++n) {
        char c=static_cast<char>(*p);
        if(c=='"' || c=='\\') { out+='\\'; out+=c; }
        else if(*p<32) { char b[7]; std::snprintf(b,sizeof b,"\\u%04x",unsigned(*p)); out+=b; }
        else out+=c;
    }
    if (s[n]) out+=" [truncated]";
    return out+'"';
}
inline bool event(const char *component,const char *code,const char *severity,
                  const char *stage,int logical_layer=-1,int physical_layer=-1,
                  int pass=-1,int64_t token=-1,int64_t count=-1,double strength=0,
                  const char *request_id="",const char *message="",
                  const char *feature="",const char *operation="",const char *backend="",
                  const char *native_code="",const char *source="",
                  const char *expected="",const char *observed="") noexcept {
    // No tensor reads/synchronization here. Never throw from logging.
    try {
        std::string s="BONSAI_DIAG_V1 {\"schema_version\":1,\"component\":"+quote(component)+
            ",\"code\":"+quote(code)+",\"severity\":"+quote(severity)+",\"data\":{\"stage\":"+quote(stage)+
            ",\"logical_layer\":"+std::to_string(logical_layer)+",\"physical_layer\":"+std::to_string(physical_layer)+
            ",\"loop_pass\":"+std::to_string(pass)+",\"token_index\":"+std::to_string(token)+
            ",\"count\":"+std::to_string(count)+",\"strength\":"+(std::isfinite(strength)?std::to_string(strength):"null")+
            ",\"request_id\":"+quote(request_id)+",\"message\":"+quote(message)+
            ",\"feature\":"+quote(feature)+",\"operation\":"+quote(operation)+
            ",\"backend\":"+quote(backend)+",\"native_code\":"+quote(native_code)+
            ",\"source\":"+quote(source)+",\"expected\":"+quote(expected)+
            ",\"observed\":"+quote(observed)+"}}\n";
        if (s.size()>15000) return false;
        static std::mutex m; std::lock_guard<std::mutex> guard(m);
        return std::fwrite(s.data(),1,s.size(),stderr)==s.size() && std::fflush(stderr)==0;
    } catch (...) { return false; }
}
inline bool graph_layer(int logical,int physical,int pass,double strength) noexcept {
    return level()<3 || event("loop_engine","GRAPH_LAYER","DEBUG","graph_build",logical,physical,pass,-1,-1,strength);
}
inline bool progress(const char *stage,int64_t tokens,const char *request) noexcept {
    return event("runtime","PROGRESS","INFO",stage,-1,-1,-1,tokens,-1,0,request);
}
inline bool non_finite(int logical,int physical,int pass,int64_t token,int64_t count,const char *request) noexcept {
    return event("numerics","NUM_NON_FINITE","ERROR","decode",logical,physical,pass,token,count,0,request,"Non-finite activation detected","hidden_state","finite_check","","","","finite elements only","non-finite elements observed; see count");
}
// Only invoke on actual completed backend operations, never while building a graph.
inline bool execution_summary(const char *feature, const char *stage, int logical,
                              int physical, int pass, int64_t completed,
                              double strength, const char *request) noexcept {
    return level()<2 || event("runtime","EXECUTION_SUMMARY","INFO",stage,logical,physical,pass,-1,completed,strength,request,"Completed visits",feature,"backend_execution");
}
inline bool stage(const char *name,const char *request) noexcept {
    return event("runtime","STAGE","INFO",name,-1,-1,-1,-1,-1,0,request);
}
// Error context helper. Caller passes native error code/name and expected/observed
// values, including allocation sizes or shape details where applicable.
inline bool failure(const char *component,const char *code,const char *stage_name,
                    const char *feature,const char *op,const char *backend,
                    const char *native_code,const char *source,const char *message,
                    const char *expected,const char *observed,const char *request,
                    int logical=-1,int physical=-1,int pass=-1,int64_t token=-1) noexcept {
    return event(component,code,"ERROR",stage_name,logical,physical,pass,token,-1,0,
                 request,message,feature,op,backend,native_code,source,expected,observed);
}
} // namespace bonsai_diag
