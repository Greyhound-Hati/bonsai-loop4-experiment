"""Best-effort local host measurements; missing counters are null, never zero."""
import os, time

def host_sample(pid):
    out={'system_ram_total_bytes':None,'system_ram_available_bytes':None,'process_rss_bytes':None,'process_private_bytes':None,'process_cpu_seconds':None}
    try:
        if os.name=='nt':
            import ctypes as c
            from ctypes import wintypes as w
            class Mem(c.Structure):
                _fields_=[('dwLength',w.DWORD),('dwMemoryLoad',w.DWORD)]+[(k,c.c_ulonglong) for k in ('ullTotalPhys','ullAvailPhys','ullTotalPageFile','ullAvailPageFile','ullTotalVirtual','ullAvailVirtual','ullAvailExtendedVirtual')]
            class Counters(c.Structure):
                _fields_=[('cb',w.DWORD),('PageFaultCount',w.DWORD)]+[(k,c.c_size_t) for k in ('PeakWorkingSetSize','WorkingSetSize','QuotaPeakPagedPoolUsage','QuotaPagedPoolUsage','QuotaPeakNonPagedPoolUsage','QuotaNonPagedPoolUsage','PagefileUsage','PeakPagefileUsage','PrivateUsage')]
            k=c.WinDLL('kernel32',use_last_error=True);ps=c.WinDLL('psapi',use_last_error=True)
            k.GlobalMemoryStatusEx.argtypes=[c.POINTER(Mem)];k.GlobalMemoryStatusEx.restype=w.BOOL
            m=Mem();m.dwLength=c.sizeof(m)
            if k.GlobalMemoryStatusEx(c.byref(m)):out.update(system_ram_total_bytes=m.ullTotalPhys,system_ram_available_bytes=m.ullAvailPhys)
            k.OpenProcess.argtypes=[w.DWORD,w.BOOL,w.DWORD];k.OpenProcess.restype=w.HANDLE;k.CloseHandle.argtypes=[w.HANDLE];k.CloseHandle.restype=w.BOOL
            h=k.OpenProcess(0x1000|0x0010,False,pid)
            if h:
                try:
                    ps.GetProcessMemoryInfo.argtypes=[w.HANDLE,c.POINTER(Counters),w.DWORD];ps.GetProcessMemoryInfo.restype=w.BOOL
                    cnt=Counters();cnt.cb=c.sizeof(cnt)
                    if ps.GetProcessMemoryInfo(h,c.byref(cnt),cnt.cb):out.update(process_rss_bytes=cnt.WorkingSetSize,process_private_bytes=cnt.PrivateUsage)
                    k.GetProcessTimes.argtypes=[w.HANDLE]+[c.POINTER(w.FILETIME)]*4;k.GetProcessTimes.restype=w.BOOL
                    ts=[w.FILETIME() for _ in range(4)]
                    if k.GetProcessTimes(h,*[c.byref(t) for t in ts]):out['process_cpu_seconds']=sum((t.dwHighDateTime<<32)+t.dwLowDateTime for t in ts[2:])/1e7
                finally:k.CloseHandle(h)
        elif os.path.exists('/proc/meminfo'):
            with open('/proc/meminfo') as f:
                vals={l.split(':')[0]:int(l.split()[1])*1024 for l in f if l.startswith(('MemTotal:','MemAvailable:'))}
            out.update(system_ram_total_bytes=vals.get('MemTotal'),system_ram_available_bytes=vals.get('MemAvailable'))
            try:
                with open(f'/proc/{pid}/stat') as f:parts=f.read().rsplit(')',1)[1].split()
                out['process_cpu_seconds']=(int(parts[11])+int(parts[12]))/os.sysconf('SC_CLK_TCK');out['process_rss_bytes']=int(parts[21])*os.sysconf('SC_PAGE_SIZE')
            except (OSError,ValueError,IndexError):pass
    except (OSError,ValueError,AttributeError,IndexError):pass
    return out
