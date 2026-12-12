// Adapted from the v0.2.0 kit JSON guard (MIT; see UPSTREAM-LICENSE.txt).
// Linear primitive matching avoids copying the rest of the document at every number.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
namespace BonsaiBenchmark {
    public sealed class JsonGuard {
        static readonly Regex Primitive=new Regex(@"\G(?:true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)",RegexOptions.CultureInvariant);
        string s; int i;
        JsonGuard(string x) { s=x; }
        public static void Check(string x) { var p=new JsonGuard(x); p.Value(0); p.Ws(); if(p.i!=x.Length) p.Bad(); }
        void Bad(){throw new FormatException("Invalid or ambiguous JSON at offset "+i);}
        void Ws(){while(i<s.Length && (s[i]==' '||s[i]=='\t'||s[i]=='\r'||s[i]=='\n'))i++;}
        bool Eat(char c){Ws();if(i<s.Length&&s[i]==c){i++;return true;}return false;}
        string Str(){Ws();if(i>=s.Length||s[i++]!='"')Bad();var b=new StringBuilder();while(i<s.Length){char c=s[i++];if(c=='"')return b.ToString();if(c<32)Bad();if(c!='\\'){b.Append(c);continue;}if(i>=s.Length)Bad();c=s[i++];switch(c){case '"':case '\\':case '/':b.Append(c);break;case 'b':b.Append('\b');break;case 'f':b.Append('\f');break;case 'n':b.Append('\n');break;case 'r':b.Append('\r');break;case 't':b.Append('\t');break;case 'u':int n;if(i+4>s.Length||!int.TryParse(s.Substring(i,4),NumberStyles.AllowHexSpecifier,CultureInfo.InvariantCulture,out n)){Bad();return null;}b.Append((char)n);i+=4;break;default:Bad();break;}}Bad();return null;}
        void Value(int depth){if(depth>32)Bad();Ws();if(i>=s.Length)Bad();if(Eat('{')){var keys=new HashSet<string>(StringComparer.OrdinalIgnoreCase);if(Eat('}'))return;do{if(!keys.Add(Str())||!Eat(':'))Bad();Value(depth+1);}while(Eat(','));if(!Eat('}'))Bad();return;}if(Eat('[')){if(Eat(']'))return;do{Value(depth+1);}while(Eat(','));if(!Eat(']'))Bad();return;}if(s[i]=='"'){Str();return;}var m=Primitive.Match(s,i);if(!m.Success)Bad();i+=m.Length;}
    }
}
