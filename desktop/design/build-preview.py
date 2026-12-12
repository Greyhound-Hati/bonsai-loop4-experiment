from pathlib import Path
p=Path(__file__).resolve().parent
shell=(p/'template.html').read_text(encoding='utf-8')
js=''.join('<script>\n'+(p/n).read_text(encoding='utf-8')+'\n</script>' for n in ('model.js','app.js'))
(p/'preview.html').write_text(shell.replace('</body>',js+'</body>'),encoding='utf-8')
