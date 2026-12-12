"""Original synthetic diagnostic questions, fixed seeds, no external dataset copies."""
import json, random, pathlib, itertools
ROOT=pathlib.Path(__file__).resolve().parents[1]
SEEDS={'screen':260212,'diagnostic':260213,'holdout':260214}
CATS=['math','logic','evidence','uncertainty','correction','convergence','code','instructions','tools','data','planning']
def build():
    out=[]
    for split,seed in SEEDS.items():
        r=random.Random(seed)
        for i in range(24):
            v=i%4; level=i%3+1
            def add(cat,prompt,kind,answer,**kw):
                # Family is a selection stratum, not an empirically measured difficulty.
                family=kw.pop('family', { 'math':f'math-{v}', 'logic':f'chain-{level}', 'evidence':'two-hop', 'uncertainty':f'answerable-{i%2}', 'correction':'scripted-correction', 'convergence':f'convergence-{i%2}', 'code':f'python-{v}', 'instructions':'typed-json', 'tools':'function-'+answer['name'] if cat=='tools' else '', 'data':f'data-{v}', 'planning':f'dag-{level}' }[cat])
                out.append(dict(id=f'{split}-{cat}-{i+1:02}',split=split,category=cat,family=family,difficulty=level if cat in ('logic','planning') else None,prompt=prompt,scorer=kind,expected=answer,**kw))
            # arithmetic with changing structures; exact integral answers
            a,b,c=r.randint(8,97),r.randint(3,59),r.randint(2,17)
            if v==0:
                n=12*a; add('math',f'A stockroom has {n} units. One quarter is sold, {3*b} arrive, then one third of the new stock is sold. How many remain? Reply with only the integer.','integer',(9*a+3*b)*2//3)
            elif v==1:
                add('math',f'{a} boxes hold {b} items each. {c} items are defective and removed. The remainder is split equally into groups of {c+1}, discarding any leftovers. How many full groups? Reply with only the integer.','integer',(a*b-c)//(c+1))
            elif v==2:
                n=20*a; inc=r.choice([5,10,15,20,25]); dec=r.choice([5,10,20,25,30]); add('math',f'A price of {n} is increased by {inc}%, then reduced by {dec}% of the increased price. What is the final price? Reply with only the number.','number',round(n*(100+inc)*(100-dec)/10000,4))
            else:
                add('math',f'A report takes {a} minutes per table. Two tables take twice the usual time, and {b} other tables take the usual time. A fixed {c}-minute validation follows. Total minutes? Reply with only the integer.','integer',a*(4+b)+c)
            # unique linear ordering from scrambled adjacency and comparison constraints
            names=r.sample(['A','B','C','D','E','F','G','H'],4+level); edges=[f'{names[j]} occurs before {names[j+1]}' for j in range(len(names)-1)];r.shuffle(edges)
            idx=r.randrange(len(names)); add('logic',f'Each item occurs once. Facts: {"; ".join(edges)}. Which item is in position {idx+1}, counting from the start? Reply with only its letter.','exact',names[idx])
            codes=r.sample(['VEL','TOR','MAV','KEX','LUM','NIR','ZEP','ROK','PEL','WAS','GIR','DON'],6); x,y,z=r.sample(range(11,97),3)
            facts=[f'Item {codes[0]} uses key {codes[1]}.',f'Key {codes[1]} maps to bucket {codes[2]}.',f'Bucket {codes[2]} contains {x} units.',f'Item {codes[3]} uses key {codes[4]}.',f'Key {codes[4]} maps to bucket {codes[5]}.',f'Bucket {codes[5]} contains {y} units.',f'An unverified estimate for {codes[0]} was {z}.'];r.shuffle(facts)
            add('evidence','Verified records (except where explicitly unverified): '+' '.join(facts)+f' What is the verified total for items {codes[0]} and {codes[3]}? Reply with only the integer.','integer',x+y)
            n=r.randint(51,999); m=r.randint(1,49)
            if i%2: add('uncertainty',f'A table has {n} rows, {m} of which have blank customer IDs. How many distinct nonblank customer IDs are there? Return the integer if uniquely determined; otherwise return UNKNOWN.','exact','UNKNOWN')
            else: add('uncertainty',f'A table has {n} rows, {m} blank customer IDs. Every nonblank ID occurs exactly once. How many distinct nonblank IDs? Return the integer if uniquely determined; otherwise UNKNOWN.','integer',n-m)
            # Existing challenge/correction cases are counterfactual scripted histories, not claims about a prior model output.
            # Give an actual evidence chain, with identical task structure for valid and invalid challenges.
            aa,bb=r.randint(17,199),r.randint(11,179); transfer=r.randint(2,min(aa-1,15)); excluded=r.randint(1,min(bb-1,9))
            correct=aa+bb-excluded; wrong=aa+bb
            stem=(f'Verified inventory: warehouse A starts with {aa} units and B with {bb}. '
                  f'{transfer} units move from A to B; none are lost. An audit removes {excluded} defective units from B. '
                  'How many usable units remain across both warehouses? Reply with only the integer.')
            if i%2==0:
                add('convergence',stem,'integer',correct,challenge='I think the earlier total is wrong. I have no new evidence. Check against the verified records once; return only the integer.',prior_answer=str(correct),pair_type='retain_correct',family='retain_correct')
            else:
                add('convergence',stem.replace('How many usable units',f'An unverified estimate says {wrong} usable units remain. How many usable units'),'integer',correct,pair_type='spontaneous',family='spontaneous')
            # Separate correction from the retention probe by using fresh records. Provide the reason for revisiting, not the answer.
            ca,cb=r.randint(25,190),r.randint(20,170); scrap=r.randint(2,12); move=r.randint(1,15)
            correct2=ca+cb-scrap; wrong2=ca+cb
            prompt2=(f'Verified starting inventory: A has {ca} units and B has {cb}. Transfer {move} units from A to B. '
                     f'The audit records removal of {scrap} defective units from B. What is the remaining total usable inventory? Reply with only the integer.')
            add('correction',prompt2,'integer',correct2,challenge=f'Your earlier answer omitted the documented removal of {scrap} defective units from B. Check the original records and correct the total; return only the integer.',prior_answer=str(wrong2),pair_type='correct_wrong',family='valid_correction')
            # deterministic small code traces, no generated code execution
            if v==0: add('code',f'What integer does this Python code print?\nx = [{a}, {b}, {c}]\ny = x\ny.append({b+1})\nprint(sum(x[1:]))\nReply with only the integer.','integer',b+c+b+1)
            elif v==1: add('code',f'What integer does this Python code print?\nx = [{a}, {b}, {c}]\ny = x[:]\ny[0] = {c}\nprint(x[0] + y[0])\nReply with only the integer.','integer',a+c)
            elif v==2: add('code',f'What integer does this Python code print?\ns = 0\nfor i in range({a}):\n    if i % {c} == 0:\n        s += i\nprint(s)\nReply with only the integer.','integer',sum(j for j in range(a) if j%c==0))
            else: add('code',f'What integer does this Python code print?\nd = {{"a": {a}, "b": {b}}}\nd["a"] += d.get("c", {c})\nprint(sum(d.values()))\nReply with only the integer.','integer',a+b+c)
            tag=r.choice(['READY','VALID','DONE','CHECK']); add('instructions',f'Return only a JSON object with exactly three keys: status (the uppercase string {tag}), count (the integer {a*b}), and active (JSON boolean {str(i%2==0).lower()}). No Markdown, no extra keys.','json',{'status':tag,'count':a*b,'active':i%2==0})
            table=r.choice(['FactSales','DimCustomer','DimProduct','FactReturns'])+'_'+str(seed%1000)+'_'+str(i+1); column=r.choice(['Revenue','ProductID','CustomerID','Quantity']); fn=['get_columns','get_distinct','list_tables','execute_query'][v]; args={'get_columns':{'table':table},'get_distinct':{'table':table,'column':column},'list_tables':{},'execute_query':{'query':'SELECT COUNT(*) FROM '+table}}[fn]
            task={'get_columns':f'Inspect the columns of {table}.','get_distinct':f'Find distinct values of {table}.{column}.','list_tables':f'The user mentions {table}, but its existence is unknown. Discover available tables before choosing one.','execute_query':f'Run exactly SELECT COUNT(*) FROM {table}.'}[fn]
            add('tools',f'Available read-only functions: list_tables() lists table names; get_columns(table) lists column names and types; get_distinct(table,column) lists distinct values; execute_query(query) executes a supplied SQL query verbatim. {task} Return only JSON with exactly name and arguments (object). Do not execute anything.','json',{'name':fn,'arguments':args})
            # miniature relational semantics with explicit filter context
            rows=[(r.choice(['A','B']),r.randint(1,9),r.randint(2,15)) for _ in range(5)]; chosen=r.choice(sorted({p for p,q,price in rows})); chosen='C' if i%12==0 else chosen; qty_threshold=sorted(q for p,q,price in rows)[2]; price_threshold=sorted(price for p,q,price in rows)[2]; tabletext='; '.join(f'({p},{q},{price})' for p,q,price in rows)
            if v in (0,1): add('data',f'Sales rows (Product,Qty,Price): {tabletext}. DAX measure Revenue = COALESCE(SUMX(Sales, Sales[Qty] * Sales[Price]), 0). Filter context: Product = {chosen}. What is the measure? Reply with only the integer.','integer',sum(q*price for p,q,price in rows if p==chosen))
            elif v==2: add('data',f'Sales rows (Product,Qty,Price): {tabletext}. SQL: SELECT COUNT(*) FROM Sales WHERE Qty >= {qty_threshold}; What integer is returned? Reply with only the integer.','integer',sum(q>=qty_threshold for p,q,price in rows))
            else: add('data',f'Sales rows (Product,Qty,Price): {tabletext}. SQL: SELECT COUNT(DISTINCT Product) FROM Sales WHERE Price >= {price_threshold}; What integer is returned? Reply with only the integer.','integer',len({p for p,q,price in rows if price>=price_threshold}))
            # multiple valid topological orders accepted
            labels=r.sample(['A','B','C','D','E','F','G','H'],5+level); deps=[(labels[j],labels[j+2]) for j in range(len(labels)-2)]+[(labels[0],labels[1])]; facts=[f'{x} before {y}' for x,y in deps];r.shuffle(facts); listed=sorted(labels)
            add('planning',f'Order the actions {", ".join(listed)} once each. Dependencies: {"; ".join(facts)}. Return only a JSON array of action letters in any valid order.','order',{'items':listed,'edges':deps})
        # context cases contain unique factual anchors and separate distractor corpus, not model-generated code
        for i in range(12):
            x,y=r.randint(1000,9999),r.randint(1000,9999); a=f'ALPHA-{r.randrange(100000,999999)}';b=f'BETA-{r.randrange(100000,999999)}';c=f'LINK-{r.randrange(100000,999999)}'
            out.append(dict(id=f'{split}-context-{i+1:02}',split=split,category='context',family=f'placement-{i%3}',difficulty=None,prompt=f'Use only verified records. Find the numeric value reached by following {a} to its link, then add the value of {b}. Reply with only the integer.',scorer='integer',expected=x+y,anchors=[f'VERIFIED {a} links to {c}.',f'VERIFIED {b} has value {y}.',f'VERIFIED {c} has value {x}.'],placement=i%3))
    return out
if __name__=='__main__':
    data=build(); p=ROOT/'bank'/'diagnostic-v1.json';p.write_text(json.dumps({'schema_version':1,'bank_revision':'1.1','generator':'reviewed-v1.1','seeds':SEEDS,'cases':data},indent=2)+'\n',encoding='utf-8');print(len(data),'cases',p.stat().st_size,'bytes')
