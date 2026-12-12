"""Allowlisted, size-bounded local evidence export. Trusted paths only."""
import zipfile, shutil, os, uuid, stat
from pathlib import Path
from .core import canonical,utc
from .storage import MiB,StorageError,RootLock,Budget
SAFE=('manifest.json','effective-config.json','result.json','state.json','incident.json','incident.txt','capture.json','resources.json','critical.jsonl','events.jsonl','flight-checkpoint.json','telemetry.jsonl')
RAW=('stdout.log','stdout.log.tail','stderr.log','stderr.log.tail','response.txt')
def export_attempt(attempt_dir,destination,*,include_raw=False,max_input_bytes=8*MiB,min_free_bytes=1024*MiB,managed_root=None,root_limit_bytes=1024*MiB):
    if max_input_bytes<=0 or min_free_bytes<0:raise ValueError('invalid export budget')
    if managed_root is not None:
        with RootLock(managed_root):return _export(attempt_dir,destination,include_raw,max_input_bytes,min_free_bytes,managed_root,root_limit_bytes)
    return _export(attempt_dir,destination,include_raw,max_input_bytes,min_free_bytes,None,root_limit_bytes)
def _export(attempt_dir,destination,include_raw,max_input_bytes,min_free_bytes,root,root_limit):
    path=Path(attempt_dir).absolute();dest=Path(destination).absolute()
    for p in (path,*path.parents,dest.parent,*dest.parent.parents):
        st=p.lstat()
        if p.is_symlink() or getattr(st,'st_file_attributes',0)&0x400:raise ValueError('linked export path refused')
    if not path.is_dir() or not (path/'manifest.json').is_file():raise ValueError('not an attempt directory')
    if dest.exists() or dest.is_symlink():raise FileExistsError(dest)
    if dest.is_relative_to(path):raise ValueError('export outside immutable attempt directory')
    included=[];total=0
    for name in SAFE+(RAW if include_raw else ()):
        f=path/name
        if f.is_symlink():raise ValueError('symlink refused')
        if f.exists():
            st=f.lstat()
            if not stat.S_ISREG(st.st_mode) or st.st_nlink!=1 or getattr(st,'st_file_attributes',0)&0x400:raise ValueError('nonregular evidence refused')
            total+=st.st_size;included.append(name)
    if total>max_input_bytes:raise StorageError('export input exceeds configured budget')
    allowance=total+64*1024
    # Worst case fallback copies the temporary archive while it still exists.
    disk_allowance=2*allowance
    if shutil.disk_usage(dest.parent).free<min_free_bytes+disk_allowance:raise StorageError('insufficient export disk space')
    if root is not None and dest.is_relative_to(Path(root).absolute()):Budget(root,root,root_limit=root_limit,run_limit=root_limit,reserve=min_free_bytes,attempt_allowance=disk_allowance).check(admission=True)
    tmp=dest.with_name(dest.name+'.'+uuid.uuid4().hex+'.tmp')
    try:
        with zipfile.ZipFile(tmp,'x',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
            for name in included:z.write(path/name,name)
            z.writestr('export-manifest.json',canonical({'schema_version':1,'exported_utc':utc(),'included':included,'input_bytes':total,'raw_included':include_raw,'privacy_notice':'Inspect configuration, paths, events and logs for sensitive data before sharing.'}))
        if tmp.stat().st_size>allowance:raise StorageError('export size exceeded budget')
        # Exclusive destination; do not overwrite existing archive.
        try:os.link(tmp,dest)
        except FileExistsError:raise
        except OSError:
            with dest.open('xb') as f:
                try:
                    with tmp.open('rb') as src:shutil.copyfileobj(src,f,1024*1024)
                except BaseException:f.close();dest.unlink(missing_ok=True);raise
    finally:tmp.unlink(missing_ok=True)
    return dest
