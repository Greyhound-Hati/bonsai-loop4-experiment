"""Browser integration smoke for the reviewed UI only. Requires Playwright/Chromium on a dev host.
Does not start PowerShell, inference, or modify any runtime. All responses are synthetic.
"""
from pathlib import Path
import json, threading, os, re
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]
TOKEN='mock-session'; CID='campaign-20261212T050000000Z-12345678'
base=json.loads((ROOT/'base-profile.json').read_text()); candidate=json.loads((ROOT/'profile-templates/layer33.json').read_text())
profiles=[dict(name='reference',role='reference',hash='ref',profile=base,depth=64,context=2048),dict(name='layer33',role='candidate',hash='layer',profile=candidate,depth=65,context=2048)]
queue=[dict(id='q0001',name='reference',role='reference',profile_hash='ref',stage='main'),dict(id='q0002',name='layer33',role='candidate',profile_hash='layer',stage='main')]
metrics=dict(planned=32,planned_scored=32,recorded=32,ok=32,missing=0,errors=0,skipped=0,scored=32,correct=24,accuracy=.75,paired=0,paired_unique=0,wins=0,losses=0,paired_delta=None,format_only=1,correct_per_hour=300,median_tokens=80,length_stops=0,matched_decode_n=0,matched_decode_delta=None,matched_effective_n=0,matched_effective_delta=None,matched_prefill_n=0,matched_prefill_delta=None,matched_spec_n=0,matched_spec_delta=None,both_correct_token_n=0,both_correct_token_delta=None,both_correct_reason_n=0,both_correct_reason_delta=None,cache_reuse_ratio=None,cache_pair_n=0,cache_warm_prompt_delta=None,cache_no_reuse=0,spec_acceptance=None)
cm=dict(metrics,correct=26,accuracy=.8125,paired=32,paired_unique=32,wins=3,losses=1,paired_delta=.0625,both_correct_token_n=23,both_correct_token_delta=-.2)
partial=dict(cm,planned=32,planned_scored=32,recorded=4,ok=4,missing=28,scored=4,correct=4,accuracy=1.,paired=4,paired_unique=4,wins=4,losses=0,paired_delta=1.)
entries=[dict(queue[0],status='complete',run_id='run-ref',summary={'all':metrics},gpu={'peak_temp':72,'peak_vram':7300},wall_ms=100000,attempt=1,error=None),dict(queue[1],status='complete',run_id='run-candidate',summary={'all':cm},gpu={'peak_temp':74,'peak_vram':7350},wall_ms=99000,attempt=1,error=None),dict(id='q0003',name='partial-high-score',role='candidate',profile_hash='other',stage='main',status='interrupted',run_id=None,summary={'all':partial},gpu=None,wall_ms=1000,attempt=1,error='Interrupted')]
row=dict(test_id='screen-math-01-d0',phase='measured',pair_key='screen-math-01-d0|1|42',request_id='req-candidate',category='math',status='ok',correct=True,format_only=False,predicted_n=42,duration_ms=1000)
reference=dict(row,request_id='req-reference',correct=False)
last_settings={}
def mock_api(path, options):
    assert options['headers']['X-Lab-Token']==TOKEN
    path=path.split('?')[0]
    if path=='/api/catalog':
        templates=[dict(name=p.stem,profile=json.loads(p.read_text())) for p in (ROOT/'profile-templates').glob('*.json')]
        return dict(profiles=templates,suites=['micro','screening','math','logic','evidence','uncertainty','correction','convergence','code','instructions','tools','data','planning','context','speed','speculation','cache'],preview_only=True)
    if path=='/api/campaigns':return dict(campaigns=[dict(id=CID,title='Mock campaign',status='complete')],busy=False)
    if path=='/api/review':return dict(id=CID,title='Mock campaign',status='complete',state=dict(entries=entries,message='Synthetic review fixture',elapsed_ms=200000,active_id=None,updated_utc='2026-12-12T05:00:00Z'),progress=None,hard_stop=None,size_bytes=500000,busy=False,worker_alive=False,profiles=profiles,settings=last_settings,bank_sha256='mock')
    if path=='/api/run':return dict(entry=entries[1],manifest=dict(profile=candidate),rows=[row],reference_rows=[reference],reference_run_id='run-ref',cases=[dict(id=row['test_id'],case=dict(prompt='synthetic existing test',expected=42))],run_id='run-candidate',limited=False)
    if path=='/api/preview':
        last_settings.clear();last_settings.update(json.loads(options['body']));return dict(candidate_count=1,grid_count=1,unvisited=0,queue=queue,profiles=profiles,rejected=[],cases=32,screen_cases=0,planned_requests=64,estimated_seconds=220,adaptive_max_additional_requests=0)
    raise ValueError(path)
def mock_request(path, options):
    if path.startswith('/api/transcript'):
        return dict(answer='42' if 'req-candidate' in path else '41',reasoning='synthetic transcript')
    return mock_api(path,options)
def main():
    # Render the actual application with an in-page mock fetch transport. No network,
    # Windows listener or CSP validation is implied by these browser checks.
    with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ.get('CHROMIUM','/usr/bin/chromium'),headless=True,args=['--no-sandbox']);page=browser.new_page(viewport={'width':1365,'height':900});errors=[];page.on('pageerror',lambda e:errors.append(str(e)));page.set_default_timeout(6000)
            page.expose_function('mockApi',mock_request)
            html=(ROOT/'web/index.html').read_text();html=re.sub(r'<script[^>]*src=[^>]*>.*?</script>','',html,flags=re.S);html=re.sub(r'<link[^>]*rel="stylesheet"[^>]*>','',html)
            page.set_content(html);page.add_style_tag(content=(ROOT/'web/style.css').read_text());page.evaluate("() => { location.hash='mock-session'; window.fetch=async (path,options)=>new Response(JSON.stringify(await window.mockApi(path,options)),{status:200,headers:{'Content-Type':'application/json'}}); }");page.add_script_tag(content=(ROOT/'web/app.js').read_text())
            page.wait_for_function("document.querySelector('#connection').textContent.includes('Preview only')")
            page.select_option('#preset','perf');page.wait_for_selector('#variationChecks');page.click('#applyVariations');page.click('#preview');page.wait_for_function("document.querySelector('#planText').textContent.includes('candidate configurations')");assert last_settings['strategy']=='performance' and last_settings['variations'];assert page.locator('#start').is_disabled()
            page.locator('#queueDetails > summary').click();assert page.locator('#queue').inner_text().find('effective profile difference')>=0
            page.screenshot(path='/tmp/bdb-setup.png',full_page=True)
            page.click('[data-tab=review]');page.wait_for_function("document.querySelector('#leaders').textContent.includes('layer33')")
            assert 'partial-high-score' not in page.locator('#leaders').inner_text();assert 'partial' in page.locator('#resultRows').inner_text();page.screenshot(path='/tmp/bdb-review.png',full_page=True)
            page.select_option('#reviewView','performance');page.wait_for_function("document.querySelector('#resultHead').textContent.includes('Raw decode')");page.select_option('#reviewView','coverage');page.wait_for_function("document.querySelector('#resultHead').textContent.includes('Missing')")
            page.get_by_role('button',name='layer33',exact=True).click();page.wait_for_selector('#detail');page.get_by_role('button',name='Inspect',exact=True).click();page.wait_for_function("document.querySelector('#referenceTranscript').textContent.includes('41')");assert '42' in page.locator('#transcriptText').inner_text()
            with page.expect_download() as dl:page.click('#exportReview')
            assert dl.value.suggested_filename.endswith('-review.html');assert not errors,errors
            page.set_viewport_size({'width':390,'height':844});page.click('[data-tab=setup]');assert page.locator('#setup').is_visible();page.screenshot(path='/tmp/bdb-mobile.png',full_page=True)
            browser.close()
    print('PASS: mock browser setup, variation controls, preview-only start block, partial result ranking, review views, paired transcript drill-down, HTML export, mobile layout. No real worker tested.')
if __name__=='__main__':main()
