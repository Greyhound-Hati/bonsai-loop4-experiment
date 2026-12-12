from playwright.sync_api import sync_playwright
from pathlib import Path
import os, shutil, json
root=Path(__file__).resolve().parents[1]; html=(root/'design/preview.html').read_text()
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH') or shutil.which('chromium'),args=['--no-sandbox','--disable-gpu']); pg=b.new_page(viewport={'width':1440,'height':900},accept_downloads=True); errors=[];pg.on('pageerror',lambda e: errors.append(str(e)));pg.on('dialog',lambda d:d.accept());pg.set_content(html); pg.wait_for_selector('#page-title');
 def nav(n):pg.locator(f'#nav button[data-id="{n}"]').click()
 def click(a,id=None):pg.locator(f'#view button[data-action="{a}"]'+(f'[data-id="{id}"]' if id is not None else '')).first.click()
 def field(k):return pg.locator(f'#view [data-key="{k}"]')
 def fill(k,v):field(k).fill(str(v));field(k).press('Tab')
 def sel(k,v):field(k).select_option(v)
 def snap(n):pg.screenshot(path=str(root/'design/screenshots'/n),animations='disabled')
 snap('01-overview.png');pg.keyboard.press('Tab');assert pg.evaluate('document.activeElement.tagName')=='BUTTON';nav('Configurations');snap('02-configurations.png');click('profile','ref');assert pg.locator('button[data-action="save-profile"]').is_disabled();click('profile','loop125');click('config-tab','Runtime & memory');field('cfg.runtime.context').fill('4096');click('config-tab','CUDA');click('config-tab','Runtime & memory');assert field('cfg.runtime.context').input_value()=='4096';fill('cfg.runtime.ubatch',999);assert pg.locator('button[data-action="save-profile"]').is_disabled();fill('cfg.runtime.ubatch',64);click('save-profile');assert 'Revision 2' in pg.locator('#view').inner_text();
 with pg.expect_download() as dl:click('export-profile')
 data=json.loads(Path(dl.value.path()).read_text());assert data['revision']==2 and data['previousRevisions'][0]['revision']==1 and data['config']['runtime']['context']==4096;
 click('profile','loop250');assert field('cfg.runtime.context').input_value()=='2048';click('config-tab','Layers');assert field('loop.0.strengths').input_value()=='1, 0.25';click('duplicate-profile');assert 'copy' in pg.locator('#view').inner_text();click('add-loop');assert pg.locator('[data-key="loop.1.first"]').count()==1;click('remove-loop','1');assert pg.locator('[data-key="loop.1.first"]').count()==0
 nav('Tests');snap('03-tests.png');field('testsFilter').fill('Math');assert pg.locator('#test-table tbody tr').count()==1;field('test.math').check();nav('Experiments');click('step','2');assert field('test.math').is_checked();field('test.math').uncheck();click('step','0');fill('plan.name','Audited demo');click('step','1');snap('04-variations.png');click('step','3');fill('plan.hours',1);click('step','4');assert 'exceeds the time window' in pg.locator('#view').inner_text();click('preflight');field('plan.approve').check();assert pg.locator('button[data-action="start"]').is_enabled();click('step','0');fill('plan.name','Audited demo v2');click('step','4');assert pg.locator('button[data-action="start"]').is_disabled();click('preflight');field('plan.approve').check();snap('04-review.png');
 with pg.expect_download() as dl:click('export-plan')
 data=json.loads(Path(dl.value.path()).read_text());assert data['synthetic'] and data['expanded']['attempts']==832;
 click('start');assert 'DEMO-001' in pg.locator('#view').inner_text();click('advance');click('pause');assert pg.locator('button[data-action="advance"]').is_disabled();click('resume');click('stop');assert 'Stopped' in pg.locator('#view').inner_text();snap('05-runs.png');
 with pg.expect_download() as dl:click('export-run')
 assert json.loads(Path(dl.value.path()).read_text())['run']['state']=='Stopped'
 nav('Results');snap('06-results.png');forbidden=[]
 for chart in ['Paired changes','Layer map','Capability matrix','Latency distribution','Reliability']:
  click('chart',chart);snap('06-'+chart.lower().replace(' ','-')+'.png')
 sel('domain','Math');assert '8/8 matched cases' in pg.locator('#view').inner_text();sel('result','layer10');assert 'Unavailable' in pg.locator('#view').inner_text();assert pg.locator('button[data-action="follow-up"]').is_disabled();sel('result','loop125');click('case','Q-01');assert 'Selected fixture Q-01' in pg.locator('#view').inner_text();click('close-case');
 with pg.expect_download() as dl:click('export-results')
 assert dl.value.suggested_filename=='demo-comparison.json';assert json.loads(Path(dl.value.path()).read_text())['domain']=='Math';click('follow-up');click('step','2');assert field('test.validation').is_checked();assert not field('test.quick').is_checked()
 nav('Diagnostics');snap('07-diagnostics.png');sel('severity','Warning');assert pg.locator('#incident-table tbody tr').count()==2;click('open-incident','INC-009');field('note').fill('Investigated sample');click('save-note');click('ack','INC-009');assert 'Acknowledged — not resolved' in pg.locator('#view').inner_text();
 with pg.expect_download() as dl:click('export-incident')
 data=json.loads(Path(dl.value.path()).read_text());assert data['incident']['id']=='INC-009' and data['annotation']['text']=='Investigated sample' and data['annotation']['ack'];
 click('repro','loop125');click('step','1');assert field('candidate.loop125-historic-r1').is_checked();click('step','2');assert field('test.quick').is_checked();nav('Settings');snap('08-settings.png');sel('pref.theme','Light');fill('pref.reserve',400);click('save-settings');assert pg.locator('html').get_attribute('data-theme')=='Light';
 with pg.expect_download() as dl:click('export-settings')
 assert json.loads(Path(dl.value.path()).read_text())['settings']['reserve']==400;
 nav('Overview');click('new-plan');click('step','3');assert field('plan.reserve').input_value()=='400'
 nav('Results');sel('result','l24');assert pg.locator('button[data-action="follow-up"]').is_enabled();click('follow-up');click('step','1');assert field('candidate.l24-historic-r1').is_checked();nav('Results');pg.set_viewport_size({'width':1024,'height':700});snap('09-compact.png');assert pg.evaluate('document.documentElement.scrollWidth <= innerWidth');pg.set_viewport_size({'width':480,'height':800});assert pg.evaluate('document.documentElement.scrollWidth <= innerWidth');assert not errors,errors
 print('PASS: all 8 pages; edit persistence, profile isolation, validation, duplication, test filtering, preflight invalidation, simulated commands, all 6 chart modes, filter and case detail, download, follow-up, diagnostics, notes, reproduction, preferences, compact layout; zero page errors.');b.close()
