"""Create a bounded, reproducible corpus from reviewed non-evaluation UTF-8 documents.
No network, no recursive directory scans, no hidden system or user files. The caller supplies
an explicit allowlist, and must review licensing, sensitivity and near-duplicate leakage.
"""
from pathlib import Path
from .extension import require, sha256_file
import hashlib


def assemble_corpus(inputs:list[Path], *, approved_root:Path, excluded_sha256:set[str], output:Path, maximum_bytes:int=512*1024)->dict:
    require(type(maximum_bytes) is int and 4096<=maximum_bytes<=2*1024*1024,'invalid corpus limit')
    root=approved_root.resolve(strict=True)
    require(output.is_absolute() and output.parent.resolve(strict=True).is_relative_to(root) and not output.exists(),'output must be new and inside approved root')
    require(inputs and len(inputs)<=128,'explicit 1–128 source files required')
    items=[];pieces=[];seen=set();total=0
    for p in inputs:
        require(p.is_absolute() and p.resolve(strict=True).is_relative_to(root) and p.is_file(),'source outside root or not a file')
        for part in (p,*p.parents):
            st=part.lstat();require(not part.is_symlink() and not (getattr(st,'st_file_attributes',0)&0x400),'source reparse point')
        with p.open('rb') as f: raw=f.read(maximum_bytes+1)
        require(len(raw)<=maximum_bytes,'source exceeds corpus limit')
        sha=hashlib.sha256(raw).hexdigest();require(sha not in excluded_sha256 and sha not in seen,'duplicate or excluded corpus source')
        seen.add(sha);text=raw.decode('utf-8-sig',errors='strict').replace('\r\n','\n').replace('\r','\n').strip()
        require(text and '\x00' not in text,'empty or binary corpus source')
        piece=(text+'\n\n').encode('utf-8');total+=len(piece);require(total<=maximum_bytes,'corpus exceeds byte limit')
        items.append({'name':p.relative_to(root).as_posix(),'sha256':sha,'bytes':len(raw)});pieces.append(piece)
    require(total>=4096,'corpus too small even for smoke')
    # Exclusive creation; owner storage gate and atomic finalization apply in the scheduler.
    with output.open('xb') as f:
        for piece in pieces:f.write(piece)
    return {'version':1,'sources':items,'bytes':total,'sha256':sha256_file(output),'exclusion_method':'exact raw file hashes only; manual near-duplicate review required'}
