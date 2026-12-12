// Independent experimental launcher. Built-in .NET only (PowerShell 5.1 / 7).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.IO;
using System.Text.RegularExpressions;

namespace BonsaiLab {
    // Reject duplicate/case-ambiguous keys BEFORE ConvertFrom-Json loses them.
    public sealed class JsonGuard {
        string s; int i;
        JsonGuard(string x) { s=x; }
        public static void Check(string x) { var p=new JsonGuard(x); p.Value(0); p.Ws(); if(p.i!=x.Length) p.Bad(); }
        void Bad(){throw new FormatException("Invalid or ambiguous JSON at offset "+i);}
        void Ws(){while(i<s.Length && (s[i]==' '||s[i]=='\t'||s[i]=='\r'||s[i]=='\n'))i++;}
        bool Eat(char c){Ws();if(i<s.Length&&s[i]==c){i++;return true;}return false;}
        string Str(){Ws();if(i>=s.Length||s[i++]!='"')Bad();var b=new StringBuilder();while(i<s.Length){char c=s[i++];if(c=='"')return b.ToString();if(c<32)Bad();if(c!='\\'){b.Append(c);continue;}if(i>=s.Length)Bad();c=s[i++];switch(c){case '"':case '\\':case '/':b.Append(c);break;case 'b':b.Append('\b');break;case 'f':b.Append('\f');break;case 'n':b.Append('\n');break;case 'r':b.Append('\r');break;case 't':b.Append('\t');break;case 'u':int n;if(i+4>s.Length||!int.TryParse(s.Substring(i,4),NumberStyles.AllowHexSpecifier,CultureInfo.InvariantCulture,out n)){Bad();return null;}b.Append((char)n);i+=4;break;default:Bad();break;}}Bad();return null;}
        void Value(int depth){if(depth>32)Bad();Ws();if(i>=s.Length)Bad();if(Eat('{')){var keys=new HashSet<string>(StringComparer.OrdinalIgnoreCase);if(Eat('}'))return;do{if(!keys.Add(Str())||!Eat(':'))Bad();Value(depth+1);}while(Eat(','));if(!Eat('}'))Bad();return;}if(Eat('[')){if(Eat(']'))return;do{Value(depth+1);}while(Eat(','));if(!Eat(']'))Bad();return;}if(s[i]=='"'){Str();return;}var m=Regex.Match(s.Substring(i),@"\A(?:true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)");if(!m.Success)Bad();i+=m.Length;}
    }
    public sealed class Sample {
        public string utc; public int used,free,temp; public string line;
    }
    public sealed class Child : IDisposable {
        readonly Process p; readonly object gate=new object(); readonly int cap; readonly bool gpu;
        readonly StringBuilder head=new StringBuilder(); readonly Queue<string> tail=new Queue<string>(); int headBytes,tailBytes; long dropped;
        readonly Queue<Sample> samples=new Queue<Sample>(); Sample latest; int low; string violation; long sampleDrops;
        public Child(string exe,string[] args,string work,IDictionary<string,string> env,int logCap,bool gpuMode){
            cap=logCap;gpu=gpuMode;
            var si=new ProcessStartInfo(exe);si.UseShellExecute=false;si.CreateNoWindow=true;si.RedirectStandardOutput=true;si.RedirectStandardError=true;si.WorkingDirectory=work;
            // All arguments are validated, fixed tokens or paths; refuse embedded quotes/control chars.
            var quoted=new List<string>();foreach(var arg in args){if(arg.IndexOfAny(new[]{'"','\r','\n','\0'})>=0||arg.EndsWith("\\"))throw new ArgumentException("Unsafe process argument");quoted.Add("\""+arg+"\"");}si.Arguments=String.Join(" ",quoted.ToArray());
            foreach(var kv in env)si.EnvironmentVariables[kv.Key]=kv.Value;
            p=new Process();p.StartInfo=si;p.OutputDataReceived+=(sender,e)=>Line(e.Data,false);p.ErrorDataReceived+=(sender,e)=>Line(e.Data,true);
            if(!p.Start())throw new InvalidOperationException("Child launch failed");
            try{p.BeginOutputReadLine();p.BeginErrorReadLine();}catch{Dispose();throw;}
        }
        void Line(string line,bool err){if(line==null)return;lock(gate){
            if(gpu&&!err){var a=line.Split(',');int u,f,t;if(a.Length>=8&&int.TryParse(a[1].Trim(),out u)&&int.TryParse(a[2].Trim(),out f)&&int.TryParse(a[3].Trim(),out t)){
                latest=new Sample{utc=DateTime.UtcNow.ToString("o",CultureInfo.InvariantCulture),used=u,free=f,temp=t,line=line};
                if(samples.Count>=128){samples.Dequeue();sampleDrops++;}samples.Enqueue(latest);
                low=f<400?low+1:0;if(t>=85||low>=2)violation="GPU safety threshold reached: "+line;return;
            }}
            string l=DateTime.UtcNow.ToString("o",CultureInfo.InvariantCulture)+(err?" stderr ":" stdout ")+line+"\n";int size=Encoding.UTF8.GetByteCount(l);if(cap<=0||size>cap/2){dropped++;return;}
            if(headBytes+size<=cap/2){head.Append(l);headBytes+=size;return;}
            while(tail.Count>0&&tailBytes+size>cap/2){tailBytes-=Encoding.UTF8.GetByteCount(tail.Dequeue());dropped++;}
            tail.Enqueue(l);tailBytes+=size;
        }}
        public int Id {get{return p.Id;}}
        public bool Exited {get{return p.HasExited;}}
        public long WorkingSet {get{try{p.Refresh();return p.WorkingSet64;}catch{return 0;}}}
        public int ExitCode {get{return p.ExitCode;}}
        public Sample Latest {get{lock(gate){return latest;}}}
        public string Violation {get{lock(gate){return violation;}}}
        public long SampleDrops {get{lock(gate){return sampleDrops;}}}
        public Sample[] Drain(){lock(gate){var a=samples.ToArray();samples.Clear();return a;}}
        public string Diagnostics(){lock(gate){return head.ToString()+"\n[omitted lines: "+dropped+"]\n"+String.Concat(tail.ToArray());}}
        public void Dispose(){try{if(!p.HasExited)p.Kill();p.WaitForExit(5000);}finally{p.Dispose();}}
    }
}
