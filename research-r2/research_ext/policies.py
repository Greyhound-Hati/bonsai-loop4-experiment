"""Small CPU-only policies. No scoring oracle may enter the generation path."""
from __future__ import annotations
from dataclasses import dataclass
import copy
import json
from .extension import require, load_json

@dataclass(frozen=True)
class FormatCheck:
    valid: bool
    code: str

# Strict, intentionally small fixture schema subset. Fail closed on unsupported constraints.
# Full existing schema checker remains authoritative in integration.
def check_format(text: str, schema: dict) -> FormatCheck:
    try:
        obj=load_json(text)
    except (ValueError,TypeError,RecursionError):
        return FormatCheck(False,'invalid_json')
    def schema_supported(s,depth=0):
        if depth>16 or not isinstance(s,dict): return False
        typ=s.get('type'); allowed={'type','enum','description'}
        if typ=='object':
            allowed|={'properties','required','additionalProperties'}
            props=s.get('properties',{}); req=s.get('required',[])
            if not isinstance(props,dict) or not isinstance(req,list) or not all(isinstance(k,str) and k in props for k in req): return False
            if type(s.get('additionalProperties',True)) is not bool: return False
            if not all(schema_supported(x,depth+1) for x in props.values()): return False
        elif typ=='array':
            allowed|={'items','minItems','maxItems'}
            if not schema_supported(s.get('items'),depth+1): return False
            lo=s.get('minItems',0); hi=s.get('maxItems',2**31-1)
            if type(lo) is not int or type(hi) is not int or not 0<=lo<=hi: return False
        elif typ not in ('string','integer','number','boolean','null'): return False
        return not set(s)-allowed and ('enum' not in s or isinstance(s['enum'],list))
    if not schema_supported(schema): return FormatCheck(False,'unsupported_schema')
    def matches(v,s,depth=0):
        if depth>16 or not isinstance(s,dict): return False
        typ=s.get('type')
        allowed={'type','enum','description'}
        if typ=='object': allowed|={'properties','required','additionalProperties'}
        if typ=='array': allowed|={'items','minItems','maxItems'}
        if set(s)-allowed: return False
        if 'enum' in s and not any(type(v) is type(e) and v==e for e in s['enum']): return False
        if typ=='object':
            if type(v) is not dict: return False
            props=s.get('properties',{}); req=s.get('required',[])
            if not isinstance(props,dict) or not isinstance(req,list): return False
            if not all(isinstance(k,str) and k in v for k in req): return False
            if s.get('additionalProperties',True) is False and set(v)-set(props): return False
            return all(matches(v[k],props[k],depth+1) for k in set(v)&set(props))
        if typ=='array':
            return type(v) is list and s.get('minItems',0)<=len(v)<=s.get('maxItems',len(v)) and 'items' in s and all(matches(x,s['items'],depth+1) for x in v)
        return {'string':type(v) is str,'integer':type(v) is int,'number':type(v) in (int,float),'boolean':type(v) is bool,'null':v is None}.get(typ,False)
    try: ok=matches(obj,schema)
    except (TypeError,ValueError,KeyError,RecursionError): ok=False
    return FormatCheck(ok,'ok' if ok else 'schema_mismatch')

def repair_body(original:dict, first_answer:str, check:FormatCheck, *, attempts:int, remaining_tokens:int, context_fits:bool, max_answer_chars:int=12000)->dict|None:
    """At most one format-only retry, after actual failed validation. No semantic answer key.
    Caller measures real tokenizer count and checks context budget, remaining deadline,
    resource guards and finish reason. Never repair failed tools or truncated requests.
    """
    if check.valid or attempts!=1 or not context_fits or type(remaining_tokens) is not int or remaining_tokens<=0 or len(first_answer)>max_answer_chars:
        return None
    if check.code not in ('invalid_json','schema_mismatch'):
        return None
    require(isinstance(original.get('messages'),list),'chat messages required')
    require(not any(k in original for k in ('tools','tool_choice','n_predict','max_completion_tokens')),'format retry cannot replay tools or accept conflicting budget fields')
    require(type(original.get('max_tokens')) is int and original['max_tokens']>0,'explicit original token budget required')
    out=copy.deepcopy(original)
    out['messages'] += [{'role':'assistant','content':first_answer}, {'role':'user','content':'The previous response failed the requested output-format validation ('+check.code+'). Return the answer in the originally requested format. Do not invent missing information or change correct content merely to fix formatting.'}]
    out['max_tokens']=min(original['max_tokens'],remaining_tokens)
    return out

def order_evidence(blocks:list[dict], order:list[str])->list[dict]:
    """Reorder pre-labelled fixture blocks only. Never infer relevance from answer key or delete facts."""
    require(all(isinstance(x,dict) and isinstance(x.get('id'),str) for x in blocks),'block IDs required')
    ids=[x['id'] for x in blocks]; require(len(ids)==len(set(ids)) and len(order)==len(ids) and set(order)==set(ids),'order must be a permutation of all blocks')
    by_id={x['id']:x for x in blocks}
    return [copy.deepcopy(by_id[i]) for i in order]

def choose_consensus(answers:list[str], *, minimum:int=2, maximum:int=3)->str|None:
    """Simple bounded exact-answer agreement heuristic; not calibrated confidence.
    Only use a fixture's PUBLIC answer extractor (not expected-answer scorer).
    Empty/malformed answers count against agreement. Never vote on tool effects or code.
    """
    require(2<=minimum<=maximum<=5 and len(answers)<=maximum,'invalid sampling budget')
    if len(answers)<minimum: return None
    counts={}
    for a in answers:
        require(isinstance(a,str),'canonical answer must be a string')
        if a: counts[a]=counts.get(a,0)+1
    if not counts: return None
    a,n=max(counts.items(),key=lambda x:x[1])
    # Stop only if current lead cannot be tied by all remaining samples.
    runner=max((v for k,v in counts.items() if k!=a),default=0)
    if n>=minimum and n>runner+maximum-len(answers): return a
    return None
