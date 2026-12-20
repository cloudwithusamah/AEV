"""Builds AEV's offline Toolbox from a built copy of azureblog.co.uk.

Usage: python build/Build-Toolbox.py <path to azureblog dist> [ui folder]

Copies the chosen tool pages into ui/toolbox/<slug>/, with the shared script bundle and data files
at ui/assets and ui/data (the paths the pages already use, because the WebView2 virtual host maps
https://aev.app/ to the ui folder). Each page loses the site header, footer and GoatCounter analytics,
and gains aev-embed.js, which sends links to the rest of the site to the user's browser instead.
"""
import json, os, re, shutil, sys

TOOLS = json.load(open(os.path.join(os.path.dirname(__file__), 'toolbox.json'), encoding='utf-8'))

def main():
    dist = sys.argv[1]
    ui = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__), '..', 'ui')
    for sub in ('toolbox', 'assets', 'data'):
        p = os.path.join(ui, sub)
        if os.path.isdir(p) and sub != 'toolbox':
            shutil.rmtree(p)
    shutil.copytree(os.path.join(dist, 'assets'), os.path.join(ui, 'assets'), ignore=shutil.ignore_patterns('exams.*', 'home.*', 'play.*', 'learn.*', 'me.*', 'ph'))
    shutil.copytree(os.path.join(dist, 'data'), os.path.join(ui, 'data'), ignore=shutil.ignore_patterns('*.ps1'))
    out = os.path.join(ui, 'toolbox')
    os.makedirs(out, exist_ok=True)
    built = []
    for t in TOOLS:
        src = os.path.join(dist, 'tools', t['slug'], 'index.html')
        if not os.path.exists(src):
            print('missing', t['slug']); continue
        s = open(src, encoding='utf-8').read()
        s = re.sub(r'<script[^>]*goatcounter[^>]*>\s*</script>', '', s)
        s = re.sub(r'<script[^>]*gc\.zgo\.at[^>]*>\s*</script>', '', s)
        s = re.sub(r'<link rel="(manifest|alternate|canonical|apple-touch-icon)"[^>]*>', '', s)
        s = s.replace('</head>', '<link rel="stylesheet" href="/toolbox/aev-embed.css"></head>', 1)
        # no service worker inside the app: the page is local and must never cache itself on its own
        s = s.replace('<head>', '<head><script>try{Object.defineProperty(navigator,"serviceWorker",{value:{register:function(){return Promise.resolve({})},getRegistrations:function(){return Promise.resolve([])},addEventListener:function(){},ready:new Promise(function(){})}})}catch(e){}</script>', 1)
        s = s.replace('</body>', '<script src="/toolbox/aev-embed.js"></script></body>', 1)
        os.makedirs(os.path.join(out, t['slug']), exist_ok=True)
        open(os.path.join(out, t['slug'], 'index.html'), 'w', encoding='utf-8').write(s)
        built.append(t['slug'])
    print(f'Toolbox: {len(built)} tools')

if __name__ == '__main__':
    main()
