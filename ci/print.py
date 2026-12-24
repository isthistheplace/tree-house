import json, subprocess, base64
for t in json.load(open('shots/manifest.json')):
    for a in t['attachments']:
        n = a['suggestedHumanReadableName']
        if not n[0].isdigit() or not a['exportedFileName'].endswith('png'): continue
        subprocess.run(['sips', '-Z', '760', '-s', 'format', 'jpeg', '-s', 'formatOptions', '60', 'shots/' + a['exportedFileName'], '--out', 'o.jpg'], capture_output=True)
        print('IMG|' + n + '|' + base64.b64encode(open('o.jpg', 'rb').read()).decode())
