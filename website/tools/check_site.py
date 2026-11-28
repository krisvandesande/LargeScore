import os, re, sys
from html.parser import HTMLParser
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "public")
VOID = {"meta","link","img","br","hr","input","source"}
class P(HTMLParser):
    def __init__(s):
        super().__init__(); s.links=[]; s.ids=set(); s.stack=[]; s.errs=[]; s.text=[]; s.skip=0
    def handle_starttag(s,t,a):
        a=dict(a)
        if "id" in a: s.ids.add(a["id"])
        for k in ("href","src"):
            if k in a: s.links.append(a[k])
        if t in ("script","style"): s.skip+=1
        if t not in VOID: s.stack.append(t)
    def handle_endtag(s,t):
        if t in ("script","style"): s.skip-=1
        if not s.stack or s.stack[-1]!=t: s.errs.append(f"mismatch </{t}> stack {s.stack[-3:]}")
        else: s.stack.pop()
    def handle_data(s,d):
        if not s.skip: s.text.append(d)
pages={}
for dp,_,fs in os.walk(ROOT):
    for f in fs:
        if f.endswith(".html"):
            p=os.path.join(dp,f); x=P(); x.feed(open(p).read()); pages[p]=x
def resolve(url):
    path,_,frag=url.partition("#")
    f=os.path.join(ROOT,path.lstrip("/"))
    if path.endswith("/") or path=="": f=os.path.join(f,"index.html")
    return f,frag
bad=0
banned=re.compile(r"\blives? (in|there)\b|where [^.]{0,30}\blive\b|load-bearing|genuinely|\bengine\b|ways? in\b|—|seamless|elevate|unlock|empower|delve|showcase|!",re.I)
for p,x in pages.items():
    rel=p[len(ROOT):]
    for e in x.errs+([f"unclosed {x.stack}"] if x.stack else []): print(rel,"HTML:",e); bad+=1
    for l in x.links:
        if l.startswith(("http","mailto")): continue
        if l.startswith("#"): f,frag=p,l[1:]
        else: f,frag=resolve(l)
        if not os.path.exists(f): print(rel,"missing",l); bad+=1
        elif frag and frag not in pages[f].ids: print(rel,"missing anchor",l); bad+=1
    txt=" ".join(x.text)
    for m in banned.finditer(txt): print(rel,"word:",repr(txt[max(0,m.start()-30):m.end()+30])); bad+=1
    src=open(p).read()
    if "<html lang=" not in src: print(rel,"no lang"); bad+=1
print(len(pages),"pages,",bad,"problems")
