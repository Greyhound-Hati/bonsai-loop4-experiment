"""Independent fixture oracle. Reviews the existing 828 cases, not additional model benchmarks.
Reads displayed prompts, not generator variables. No model output is ever executed.
"""
from pathlib import Path
import collections, contextlib, decimal, io, itertools, json, re, sqlite3
ROOT=Path(__file__).resolve().parents[1]

def find(pattern,s):
    m=re.search(pattern,s)
    if not m: raise ValueError(f'Unrecognized fixture: {pattern}: {s}')
    return m.groups()

def audit(c):
    p=c['prompt']; cat=c['category']; ans=c['expected']; nums=lambda pat:tuple(map(int,find(pat,p)))
    if cat=='math':
        if 'stockroom' in p:
            a,b=nums(r'has (\d+) units.*?(\d+) arrive'); q=decimal.Decimal(a)*decimal.Decimal('0.75')+b; expected=q*2/3
        elif 'boxes hold' in p:
            a,b,d,g=nums(r'(\d+) boxes hold (\d+) items each\. (\d+) items.*?groups of (\d+)');assert a*b>=d;expected=divmod(a*b-d,g)[0]
        elif 'price of' in p:
            a,b,d=nums(r'price of (\d+) is increased by (\d+)%, then reduced by (\d+)%');expected=decimal.Decimal(a)*(100+b)*(100-d)/10000
        else:
            a,b,d=nums(r'takes (\d+) minutes per table.*?(\d+) other tables.*?fixed (\d+)-minute');expected=2*a*2+b*a+d
        assert decimal.Decimal(str(ans))==expected
    elif cat=='logic':
        edges=re.findall(r'([A-H]) occurs before ([A-H])',p); pos=int(find(r'position (\d+)',p)[0])-1;nodes=sorted(set(itertools.chain.from_iterable(edges)))
        valid=[x for x in itertools.permutations(nodes) if all(x.index(a)<x.index(b) for a,b in edges)];assert len(valid)==1 and valid[0][pos]==ans
    elif cat=='evidence':
        items=dict(re.findall(r'Item (\w+) uses key (\w+)',p)); keys=dict(re.findall(r'Key (\w+) maps to bucket (\w+)',p)); buckets={k:int(v) for k,v in re.findall(r'Bucket (\w+) contains (\d+)',p)};a,b=find(r'total for items (\w+) and (\w+)',p);assert sum(buckets[keys[items[x]]] for x in (a,b))==ans
    elif cat=='uncertainty':
        a,b=nums(r'has (\d+) rows, (\d+)');assert a-b>=2;assert ans==(a-b if 'exactly once' in p else 'UNKNOWN')
    elif cat in ('correction','convergence'):
        if cat=='correction': a,b,m,d=nums(r'A has (\d+) units and B has (\d+)\. Transfer (\d+) units.*?removal of (\d+) defective')
        else: a,b,m,d=nums(r'A starts with (\d+) units and B with (\d+)\. (\d+) units move.*?removes (\d+) defective')
        assert a>=m and b+m>=d and a-m+b+m-d==ans
        if c.get('pair_type')=='retain_correct':assert c['prior_answer']==str(ans) and 'no new evidence' in c['challenge']
        if c.get('pair_type')=='correct_wrong':assert c['prior_answer']==str(a+b) and str(d)+' defective' in c['challenge']
    elif cat=='code':
        # Execute only the known trusted fixture file contents, never anything emitted by Bonsai.
        snippet=p.split('\n',1)[1].rsplit('\nReply with only the integer.',1)[0];out=io.StringIO()
        with contextlib.redirect_stdout(out):exec(compile(snippet,'trusted fixture','exec'),{})
        assert int(out.getvalue())==ans
    elif cat=='instructions':
        tag,count,active=find(r'uppercase string (\w+)\), count \(the integer (\d+)\), and active \(JSON boolean (true|false)',p)
        assert ans=={'status':tag,'count':int(count),'active':active=='true'}
    elif cat=='tools':
        if 'Inspect the columns of' in p: expected={'name':'get_columns','arguments':{'table':find(r'Inspect the columns of (\w+)',p)[0]}}
        elif 'Find distinct values of' in p:
            t,col=find(r'Find distinct values of (\w+)\.(\w+)',p);expected={'name':'get_distinct','arguments':{'table':t,'column':col}}
        elif 'existence is unknown' in p:expected={'name':'list_tables','arguments':{}}
        else:expected={'name':'execute_query','arguments':{'query':find(r'Run exactly (SELECT COUNT\(\*\) FROM \w+)',p)[0]}}
        assert ans==expected
    elif cat=='data':
        rows=[(a,int(b),int(d)) for a,b,d in re.findall(r'\(([AB]),(\d+),(\d+)\)',p)];assert len(rows)==5
        # SQL oracle for both relational aggregation and the specified simple DAX filter.
        with sqlite3.connect(':memory:') as db:
            db.execute('create table Sales(Product text,Qty integer,Price integer)');db.executemany('insert into Sales values(?,?,?)',rows)
            if 'DAX measure' in p:
                filter_=find(r'Filter context: Product = ([ABC])',p)[0];assert 'COALESCE' in p
                expected=db.execute('select coalesce(sum(Qty*Price),0) from Sales where Product=?',(filter_,)).fetchone()[0]
            else:query=find(r'SQL: (SELECT COUNT\(.*?\) FROM Sales WHERE (?:Qty|Price) >= \d+);',p)[0];expected=db.execute(query).fetchone()[0]
        assert expected==ans
    elif cat=='planning':
        items=find(r'Order the actions ([A-H, ]+) once each',p)[0].split(', ');edges=re.findall(r'([A-H]) before ([A-H])',p);assert sorted(items)==sorted(ans['items']);assert set(edges)=={tuple(x) for x in ans['edges']};remaining=set(items);done=set()
        while remaining:
            valid={x for x in remaining if all(a in done for a,b in edges if b==x)};assert valid;remaining-=valid;done|=valid
    elif cat=='context':
        a,b=find(r'following (ALPHA-\d+) to its link, then add the value of (BETA-\d+)',p);text=' '.join(c['anchors']);links=dict(re.findall(r'VERIFIED (ALPHA-\d+) links to (LINK-\d+)',text));values={k:int(v) for k,v in re.findall(r'VERIFIED (\w+-\d+) has value (\d+)',text)};assert values[links[a]]+values[b]==ans
    else:raise ValueError(cat)

def main():
    cases=json.loads((ROOT/'bank'/'diagnostic-v1.json').read_text())['cases']; counts=collections.Counter();original_ids=None
    for c in cases:
        try:audit(c)
        except Exception as e:raise AssertionError(c['id']) from e
        counts[c['category']]+=1
    assert len(cases)==828 and len({c['id'] for c in cases})==828
    for split in ('screen','diagnostic','holdout'):
        bank=[c for c in cases if c['split']==split]
        assert collections.Counter(c['expected']['name'] for c in bank if c['category']=='tools')==dict.fromkeys(('list_tables','get_columns','get_distinct','execute_query'),6)
        assert collections.Counter(c.get('pair_type') for c in bank if c['category']=='convergence')=={'retain_correct':12,'spontaneous':12}
        assert sum(c['expected']==0 for c in bank if c['category']=='data')==2
    print('Independent prompt-derived answer audit passed:',len(cases),'existing cases;',dict(sorted(counts.items())))
if __name__=='__main__':main()
