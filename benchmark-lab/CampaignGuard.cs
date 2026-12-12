// Windows-only process containment and independent watchdog. No CUDA or driver changes.
using System;
using System.IO;
using System.Diagnostics;
using System.Globalization;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;

namespace BonsaiBenchmark {
    public sealed class CampaignGuard : IDisposable {
        [StructLayout(LayoutKind.Sequential)] struct BasicLimits {
            public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
            public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass, SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)] struct IoCounters { public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount, ReadTransferCount, WriteTransferCount, OtherTransferCount; }
        [StructLayout(LayoutKind.Sequential)] struct ExtendedLimits { public BasicLimits BasicLimitInformation; public IoCounters IoInfo; public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed; }
        [StructLayout(LayoutKind.Sequential)] struct MemStatus { public uint Length, Load; public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtendedVirtual; }
        [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr attributes,string name);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job,int info,ref ExtendedLimits limits,uint size);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool AssignProcessToJobObject(IntPtr job,IntPtr process);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool TerminateJobObject(IntPtr job,uint code);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll",SetLastError=true)] static extern uint SetThreadExecutionState(uint flags);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool GlobalMemoryStatusEx(ref MemStatus status);
        const uint KillOnClose=0x2000, Continuous=0x80000000, SystemRequired=1;
        readonly IntPtr job; readonly Thread thread; readonly Stopwatch timer=Stopwatch.StartNew(); readonly long maxMs;
        readonly string dir, stopFile; readonly bool awake;
        readonly object gate=new object(); object gpu; long phaseDeadline, lastHeartbeat, stopSeen=-1; volatile bool done, ready;
        string error;
        public CampaignGuard(string campaignDirectory,double maxHours,bool keepAwake) {
            if(maxHours<=0 || double.IsNaN(maxHours)||double.IsInfinity(maxHours))throw new ArgumentException("Invalid deadline");
            dir=campaignDirectory;stopFile=Path.Combine(dir,"stop.request");awake=keepAwake;maxMs=(long)(maxHours*3600000.0);lastHeartbeat=timer.ElapsedMilliseconds;
            job=CreateJobObject(IntPtr.Zero,null);if(job==IntPtr.Zero)throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),"CreateJobObject failed");
            var lim=new ExtendedLimits();lim.BasicLimitInformation.LimitFlags=KillOnClose;
            if(!SetInformationJobObject(job,9,ref lim,(uint)Marshal.SizeOf(typeof(ExtendedLimits)))){int e=Marshal.GetLastWin32Error();CloseHandle(job);throw new System.ComponentModel.Win32Exception(e,"Set kill-on-close failed");}
            // Assign this dedicated worker BEFORE launching any experimental children. No breakaway allowed.
            using(var self=Process.GetCurrentProcess()) {if(!AssignProcessToJobObject(job,self.Handle)){int e=Marshal.GetLastWin32Error();CloseHandle(job);throw new System.ComponentModel.Win32Exception(e,"Cannot contain worker in Windows Job Object; do not run unattended");}}
            thread=new Thread(Watch);thread.IsBackground=true;thread.Name="Bonsai campaign watchdog";thread.Start();
            for(int i=0;i<100&&!ready;i++)Thread.Sleep(20);if(!ready||error!=null)throw new InvalidOperationException(error??"Watchdog startup timeout");
        }
        public long ElapsedMs { get {return timer.ElapsedMilliseconds;} }
        public bool DeadlineReached {get{return timer.ElapsedMilliseconds>=maxMs;}}
        public bool StopRequested {get{return File.Exists(stopFile);}}
        public void Beat(){lock(gate){lastHeartbeat=timer.ElapsedMilliseconds;}}
        public void SetPhaseLimit(int seconds){lock(gate){phaseDeadline=seconds==0?0:timer.ElapsedMilliseconds+seconds*1000L;lastHeartbeat=timer.ElapsedMilliseconds;}}
        public void Attach(object gpuSampler){if(gpuSampler==null)throw new ArgumentNullException("gpuSampler");lock(gate){gpu=gpuSampler;lastHeartbeat=timer.ElapsedMilliseconds;}}
        public void Detach(){lock(gate){gpu=null;lastHeartbeat=timer.ElapsedMilliseconds;}}
        static object Prop(object o,string name){return o.GetType().GetProperty(name,BindingFlags.Public|BindingFlags.Instance).GetValue(o,null);}
        static object Field(object o,string name){return o.GetType().GetField(name,BindingFlags.Public|BindingFlags.Instance).GetValue(o);}
        static string Escape(string s){return s.Replace("\\","\\\\").Replace("\"","\\\"").Replace("\r"," ").Replace("\n"," ").Replace("\t"," ");}
        void HardStop(string reason){
            try{var p=Path.Combine(dir,"hard-stop.json");var temp=p+".tmp-"+Guid.NewGuid().ToString("N");string text="{\"utc\":\""+DateTime.UtcNow.ToString("o",CultureInfo.InvariantCulture)+"\",\"reason\":\""+Escape(reason)+"\"}";using(var f=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None)){var b=System.Text.Encoding.UTF8.GetBytes(text);f.Write(b,0,b.Length);f.Flush(true);}File.Move(temp,p);}catch{}
            // This worker belongs to the job too. Any incomplete attempt stays on disk and requires review.
            TerminateJobObject(job,71);Environment.FailFast(reason);
        }
        void Watch(){
            bool held=false;
            try{
                if(awake){held=SetThreadExecutionState(Continuous|SystemRequired)!=0;if(!held){error="Cannot acquire temporary system-awake request";ready=true;return;}}
                ready=true;long lastDisk=0;
                while(!done){
                    long now=timer.ElapsedMilliseconds,phase,beat;object g;lock(gate){phase=phaseDeadline;beat=lastHeartbeat;g=gpu;}
                    if(now>maxMs+30000)HardStop("Campaign exceeded wall deadline and cleanup grace");
                    if(File.Exists(stopFile)){if(stopSeen<0)stopSeen=now;if(now-stopSeen>30000)HardStop("User stop did not complete within cleanup grace");}
                    if(phase>0&&now>phase)HardStop("Worker phase exceeded watchdog deadline");
                    if(g!=null){
                        // Hold gate while reflecting so Detach/Dispose cannot race the sampler.
                        lock(gate){if(Object.ReferenceEquals(g,gpu)){
                            if((bool)Prop(g,"Exited"))HardStop("GPU sampler exited");
                            var violation=Prop(g,"Violation") as string;if(!String.IsNullOrEmpty(violation))HardStop(violation);
                            var sample=Prop(g,"Latest");if(sample==null)HardStop("No GPU telemetry");
                            DateTime stamp=DateTime.Parse((string)Field(sample,"utc"),CultureInfo.InvariantCulture,DateTimeStyles.RoundtripKind).ToUniversalTime();
                            if((DateTime.UtcNow-stamp).TotalSeconds>10)HardStop("GPU telemetry stale");
                            if(now-beat>90000)HardStop("Worker stopped checking safety during active inference");
                        }}
                    }
                    if(now-lastDisk>5000){lastDisk=now;var drive=new DriveInfo(Path.GetPathRoot(dir));if(drive.AvailableFreeSpace<2L*1024*1024*1024)HardStop("Free disk reserve breached");var m=new MemStatus();m.Length=(uint)Marshal.SizeOf(typeof(MemStatus));if(!GlobalMemoryStatusEx(ref m))HardStop("Host RAM telemetry unavailable");if(m.AvailPhys<1024UL*1024*1024)HardStop("Available physical RAM below 1 GiB");}
                    Thread.Sleep(500);
                }
            }catch(Exception e){if(!done){error=e.Message;ready=true;HardStop("Watchdog failure: "+e.Message);}}
            finally{if(held)SetThreadExecutionState(Continuous);}
        }
        public void Dispose(){done=true;thread.Join(3000);/* Keep job handle until worker exits: closing it here would kill the member worker before its final output. */}
    }
}
