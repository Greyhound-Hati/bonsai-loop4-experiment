// Small bounded loopback-only HTTP/1.x listener; no external assets, no URL ACL or admin required.
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Collections.Generic;
using System.Diagnostics;
namespace BonsaiBenchmark {
    public sealed class LocalRequest : IDisposable {
        readonly TcpClient client; readonly NetworkStream stream;
        public string Method, Target, Body; public Dictionary<string,string> Headers=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        internal LocalRequest(TcpClient c){client=c;c.ReceiveTimeout=2000;c.SendTimeout=3000;stream=c.GetStream();
            try{var clock=Stopwatch.StartNew();var bytes=new List<byte>();int x;while(bytes.Count<16384&&(x=stream.ReadByte())>=0){if(clock.ElapsedMilliseconds>3000)throw new IOException("HTTP header deadline");bytes.Add((byte)x);int n=bytes.Count;if(n>=4&&bytes[n-4]==13&&bytes[n-3]==10&&bytes[n-2]==13&&bytes[n-1]==10)break;}
                int len=bytes.Count;if(len<4||bytes[len-4]!=13||bytes[len-3]!=10||bytes[len-2]!=13||bytes[len-1]!=10)throw new InvalidDataException("Invalid HTTP header");
                var lines=Encoding.ASCII.GetString(bytes.ToArray()).Split(new[]{"\r\n"},StringSplitOptions.None);var start=lines[0].Split(' ');if(start.Length!=3||!(start[2]=="HTTP/1.1"||start[2]=="HTTP/1.0"))throw new InvalidDataException("Bad request");Method=start[0];Target=start[1];if(Target.Length>2048||!Target.StartsWith("/")||Target.StartsWith("//"))throw new InvalidDataException("Invalid target");
                for(int i=1;i<lines.Length;i++){if(lines[i].Length==0)break;int j=lines[i].IndexOf(':');if(j<=0)throw new InvalidDataException("Bad header");string k=lines[i].Substring(0,j),v=lines[i].Substring(j+1).Trim();if(Headers.ContainsKey(k))throw new InvalidDataException("Duplicate header");Headers.Add(k,v);}
                if(Headers.ContainsKey("Transfer-Encoding"))throw new InvalidDataException("Chunked body not accepted");int nbody=0;string value;if(Headers.TryGetValue("Content-Length",out value)&&(!Int32.TryParse(value,out nbody)||nbody<0||nbody>4*1024*1024))throw new InvalidDataException("Body too large");
                var body=new byte[nbody];int offset=0;while(offset<nbody){if(clock.ElapsedMilliseconds>6000)throw new IOException("HTTP body deadline");int got=stream.Read(body,offset,nbody-offset);if(got<=0)throw new EndOfStreamException();offset+=got;}Body=new UTF8Encoding(false,true).GetString(body);
            }catch{Dispose();throw;}
        }
        public string Header(string key){string value;return Headers.TryGetValue(key,out value)?value:"";}
        public void Reply(int status,string mime,string text){ReplyBytes(status,mime,Encoding.UTF8.GetBytes(text??""));}
        public void ReplyBytes(int status,string mime,byte[] b){if(b.Length>32*1024*1024)throw new InvalidDataException("Response too large");string msg=status==200?"OK":status==202?"Accepted":status==400?"Bad Request":status==403?"Forbidden":status==404?"Not Found":status==409?"Conflict":"Error";
            string head="HTTP/1.1 "+status+" "+msg+"\r\nContent-Type: "+mime+"\r\nContent-Length: "+b.Length+"\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'\r\n\r\n";var h=Encoding.ASCII.GetBytes(head);stream.Write(h,0,h.Length);stream.Write(b,0,b.Length);stream.Flush();}
        public void Dispose(){try{stream.Dispose();}finally{client.Close();}}
    }
    public sealed class LocalHttp : IDisposable {
        readonly TcpListener listener;
        public LocalHttp(int port){listener=new TcpListener(IPAddress.Loopback,port);listener.Server.ExclusiveAddressUse=true;listener.Start(8);}
        public LocalRequest Accept(){if(!listener.Pending())return null;var c=listener.AcceptTcpClient();try{return new LocalRequest(c);}catch{c.Close();return null;}}
        public void Dispose(){listener.Stop();}
    }
}
