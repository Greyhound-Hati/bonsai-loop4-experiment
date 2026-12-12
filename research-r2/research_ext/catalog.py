"""Resolve bundled catalog into immutable profile copies; no scheduling side effects."""
from pathlib import Path
import copy
from .extension import load_json, validate_extension, require

def load_catalog():
    data=load_json(Path(__file__).with_name('candidates.json').read_text(encoding='utf-8'))
    rows=data['candidates']; require(len({x['id'] for x in rows})==len(rows),'duplicate candidate')
    return {x['id']:x for x in rows}

def resolve(profile:dict, candidate_id:str, caps:set[str])->dict:
    rows=load_catalog(); require(candidate_id in rows,'unknown candidate')
    row=rows[candidate_id]; require(set(row.get('requires',[]))<=caps,'missing candidate prerequisites')
    p=copy.deepcopy(profile)
    require('research_r2' not in p,'clone non-R2 reference; combined experiments require separate explicit profile')
    if row.get('group')=='memory': require(not p.get('loops'),'start memory candidates with loops disabled')
    if 'sampling_delta' in row:
        ext=copy.deepcopy(rows['R2-S00']['research_r2'])
        ext['sampling'].update(row['sampling_delta'])
    else: ext=copy.deepcopy(row['research_r2'])
    for k,v in row.get('profile_delta',{}).items(): p[k].update(v)
    p['research_r2']=validate_extension(ext)
    return p
