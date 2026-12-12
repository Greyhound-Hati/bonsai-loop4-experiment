#include "../runtime/bonsai_diag.hpp"
int main() {
    if (!bonsai_diag::event("runtime","STAGE","INFO","graph_build")) return 1;
    if (!bonsai_diag::graph_layer(32,28,1,0.125)) return 2;
    if (!bonsai_diag::progress("decode",1,"test-req")) return 3;
    if (!bonsai_diag::non_finite(35,31,1,2,128,"test-req")) return 4;
    return 0;
}
