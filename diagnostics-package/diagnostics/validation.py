"""Pure validators for observed execution evidence. Host supplies architecture-specific
expectations; never infer cache or speculative semantics from graph construction.
"""
import math

def check_execution(expected,observed):
    """Both dictionaries map explicitly named invariants to expected/observed data.
    Use actual backend counters and committed state, not values copied from config.
    A missing observation fails the verification, rather than silently passing.
    Each invariant: id, expected, actual source, code, location (optional).
    """
    failures=[]
    for key,rule in expected.items():
        if not isinstance(rule,dict) or 'expected' not in rule:raise ValueError(f'bad invariant definition: {key}')
        row=observed.get(key)
        wanted=rule['expected'];actual=None if not isinstance(row,dict) else row.get('value')
        if not isinstance(row,dict) or row.get('source') not in ('backend_execution','committed_state','runtime_observation') or 'value' not in row:
            failures.append({'id':key,'code':'FEATURE_NOT_EXECUTED','message':'Missing actual execution evidence','expected':wanted,'observed':row,'location':rule.get('location')});continue
        tol=rule.get('absolute_tolerance')
        if tol is not None:
            if type(tol) not in (int,float) or not math.isfinite(tol) or tol<0:raise ValueError('invalid tolerance')
            same=type(actual) in (int,float) and type(wanted) in (int,float) and math.isfinite(actual) and math.isfinite(wanted) and abs(actual-wanted)<=tol
        else:
            from .core import digest
            try:same=digest(actual)==digest(wanted)
            except (ValueError,TypeError):same=False
        if not same:failures.append({'id':key,'code':rule.get('code','TEST_ASSERT_FAILED'),'message':'Execution invariant mismatch','expected':wanted,'observed':actual,'source':row['source'],'location':rule.get('location')})
    return failures
