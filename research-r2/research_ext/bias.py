"""Narrow reader for the pinned upstream mean-center writer only (GGUF v3 LE, F32 1D).
Not a general-purpose GGUF parser. Fail closed if upstream format changes.
"""
from __future__ import annotations
import math, struct, io
from pathlib import Path
from .extension import require, ConfigError

def inspect_bias(path:Path, *, layer_ids:list[int], effective_rotation:bool, width:int=1024)->dict:
    require(len(layer_ids)==16 and len(set(layer_ids))==16 and all(type(i) is int and 0<=i<64 for i in layer_ids),'invalid verified attention layer map')
    require(type(effective_rotation) is bool and type(width) is int and width>0,'invalid bias shape or rotation')
    with path.open('rb') as f: data=f.read(1024*1024+1)
    require(len(data)<=1024*1024,'bias exceeds 1 MiB format guard')
    b=io.BytesIO(data)
    def read(n):
        x=b.read(n);require(len(x)==n,'truncated GGUF');return x
    def u32(): return struct.unpack('<I',read(4))[0]
    def u64(): return struct.unpack('<Q',read(8))[0]
    def string():
        n=u64();require(n<=1024,'unexpected GGUF string length');return read(n).decode('utf-8')
    require(read(4)==b'GGUF' and u32()==3,'unexpected GGUF version/magic')
    nt,nk=u64(),u64();require(nt==16 and 2<=nk<=3,'unexpected GGUF metadata or tensor count')
    meta={}
    for _ in range(nk):
        key=string(); t=u32(); require(key not in meta,'duplicate GGUF key')
        if key=='general.type' and t==8: val=string()
        elif key=='kv_mean_center.k_rot' and t==7:
            raw=read(1); require(raw in (b'\0',b'\1'),'invalid GGUF bool');val=raw==b'\1'
        elif key=='general.alignment' and t==4: val=u32()
        else: raise ConfigError(f'unexpected bias metadata: {key}')
        meta[key]=val
    require(meta.get('general.type')=='kv-mean-center' and meta.get('kv_mean_center.k_rot') is effective_rotation,'bias type or rotation mismatch')
    alignment=meta.get('general.alignment',32);require(alignment in (8,16,32,64,128,256),'unexpected alignment')
    expected={f'kv_bar.blk.{i}.k' for i in layer_ids}; tensors={}
    for _ in range(nt):
        name=string();require(name in expected and name not in tensors,'unexpected or duplicate bias tensor')
        require(u32()==1 and u64()==width and u32()==0,'unexpected bias shape/type')
        off=u64();require(off%alignment==0,'unaligned tensor offset');tensors[name]=off
    start=(b.tell()+alignment-1)//alignment*alignment
    ranges=[];nonzero=0
    for name,offset in tensors.items():
        lo=start+offset;hi=lo+width*4;require(start<=lo<hi<=len(data),'bias payload outside file')
        ranges.append((lo,hi)); vals=struct.unpack_from('<'+'f'*width,data,lo)
        require(all(math.isfinite(x) for x in vals),'non-finite bias values')
        nonzero+=sum(x!=0 for x in vals)
    ranges.sort();require(all(a[1]<=z[0] for a,z in zip(ranges,ranges[1:])),'overlapping bias payload')
    require(nonzero>0,'all-zero calibration artifact')
    return {'attention_layer_ids':sorted(layer_ids),'width':width,'effective_rotation':effective_rotation,'tensor_count':nt,'nonzero_values':nonzero,'bytes':len(data)}
