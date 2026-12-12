"""Bounded capture and disk admission. One exclusive owner of the storage root.
No automatic deletion. Limits apply to managed files, not model files or OS dumps.
"""
import collections, os, shutil, threading, time
from pathlib import Path
MiB=1024**2
class StorageError(RuntimeError):
    def __init__(self,message,code='DISK_BUDGET_EXCEEDED'):
        super().__init__(message);self.code=code

def tree_bytes(root):
    root=Path(root)
    if not root.exists() and not root.is_symlink():return 0
    if root.exists() or root.is_symlink():
        st=root.lstat()
        if root.is_symlink() or getattr(st,'st_file_attributes',0)&0x400:raise StorageError(f'Linked root refused: {root}')
    total=0
    for folder, dirs, files in os.walk(root, followlinks=False, onerror=lambda e: (_ for _ in ()).throw(e)):
        for name in dirs+files:
            p=Path(folder)/name
            try:st=p.lstat()
            except FileNotFoundError:continue # a bounded temporary checkpoint was atomically replaced
            if p.is_symlink() or getattr(st,'st_file_attributes',0)&0x400:
                raise StorageError(f'Linked/reparse path refused: {p}')
            if name in files: total+=st.st_size
    return total

class Budget:
    def __init__(self,root,run,*,root_limit=1024*MiB,run_limit=256*MiB,reserve=1024*MiB,attempt_allowance=12*MiB):
        if any(type(x) is not int or x<0 for x in (root_limit,run_limit,reserve,attempt_allowance)) or not attempt_allowance:
            raise ValueError('invalid storage budget')
        self.root=Path(root); self.run=Path(run); self.root_limit=root_limit; self.run_limit=run_limit; self.reserve=reserve; self.allowance=attempt_allowance
    def check(self,admission=False):
        extra=self.allowance if admission else 0
        root_bytes=tree_bytes(self.root); run_bytes=tree_bytes(self.run)
        free=shutil.disk_usage(self.root).free
        # Allow enough room for an entire worst-case attempt before launching it.
        for observed,limit,code in [(root_bytes+extra,self.root_limit,'root'),(run_bytes+extra,self.run_limit,'campaign')]:
            if observed>limit: raise StorageError(f'{code} storage budget: projected {observed} bytes exceeds {limit}')
        if free<self.reserve+extra: raise StorageError(f'disk free {free} bytes; need {self.reserve+extra}','DISK_SPACE_LOW')
        return {'root_bytes':root_bytes,'run_bytes':run_bytes,'disk_free_bytes':free}

class HeadTail:
    """Keep first half of bytes on disk; rolling last half in RAM, checkpointed.
    Raw head is exact; tail is separate, never presented as contiguous output.
    No unbounded allocations for a flood. Single writer; snapshot every second.
    """
    def __init__(self,path,limit):
        if type(limit) is not int or limit<2: raise ValueError('stream limit must be >=2')
        self.path=Path(path); self.head_limit=limit//2; self.tail_limit=limit-self.head_limit
        self.head=self.path.open('xb',buffering=0);self.tail_path=self.path.with_name(self.path.name+'.tail');self.tail=bytearray();self.total=0;self.head_size=0;self.last=0;self.closed=False
    def write(self,chunk):
        self.total+=len(chunk); first=chunk[:max(0,self.head_limit-self.head_size)];self.head.write(first);self.head_size+=len(first)
        self.tail.extend(chunk[len(first):]);
        if len(self.tail)>self.tail_limit: del self.tail[:-self.tail_limit]
        if time.monotonic()-self.last>=1:self.checkpoint()
    def checkpoint(self):
        if self.tail:
            tmp=self.tail_path.with_suffix(self.tail_path.suffix+'.tmp')
            with tmp.open('wb') as f:f.write(self.tail)
            os.replace(tmp,self.tail_path)
        self.last=time.monotonic()
    def close(self):
        if self.closed:return
        try:
            # If it all fits, reconstruct original file for legacy validators.
            if self.total==self.head_size+len(self.tail):
                self.head.write(self.tail);self.head_size+=len(self.tail);self.tail.clear();self.tail_path.unlink(missing_ok=True)
            else:self.checkpoint()
            os.fsync(self.head.fileno())
        finally:self.head.close();self.closed=True
    def stats(self):
        kept=self.head_size+len(self.tail)
        return {'received_bytes':self.total,'retained_bytes':kept,'omitted_bytes':self.total-kept,'head_file':self.path.name,'tail_file':self.tail_path.name if self.tail else None}

class RootLock:
    """Cooperative cross-platform process lock; OS releases it on crash.
    All managed writers must use this lock or host equivalent, not both nested.
    """
    def __init__(self,root):self.root=Path(root);self.f=None
    def __enter__(self):
        self.root.mkdir(parents=True,exist_ok=True)
        for p in (self.root.absolute(),*self.root.absolute().parents):
            st=p.lstat()
            if p.is_symlink() or getattr(st,'st_file_attributes',0)&0x400:raise StorageError(f'Linked root ancestor refused: {p}')
        path=self.root/'.diagnostics.lock'
        if path.is_symlink() or (path.exists() and getattr(path.lstat(),'st_file_attributes',0)&0x400):raise StorageError('linked lock refused')
        self.f=path.open('a+b');self.f.seek(0,2)
        if not self.f.tell():self.f.write(b'0');self.f.flush()
        self.f.seek(0)
        try:
            if os.name=='nt':
                import msvcrt;msvcrt.locking(self.f.fileno(),msvcrt.LK_NBLCK,1)
            else:
                import fcntl;fcntl.flock(self.f.fileno(),fcntl.LOCK_EX|fcntl.LOCK_NB)
        except OSError as e:self.f.close();raise StorageError('diagnostics root already has an active writer') from e
        return self
    def __exit__(self,*args):self.f.close()
