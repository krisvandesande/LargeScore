def lum(h):
    h=h.lstrip('#'); c=[int(h[i:i+2],16)/255 for i in (0,2,4)]
    c=[x/12.92 if x<=0.04045 else ((x+0.055)/1.055)**2.4 for x in c]
    return 0.2126*c[0]+0.7152*c[1]+0.0722*c[2]
def r(a,b):
    la,lb=sorted((lum(a),lum(b)),reverse=True); return (la+0.05)/(lb+0.05)
modes={"light":dict(bg="#ffffff",surface="#f2f4f8",text="#141414",muted="#3f4247",line="#6b7280",accent="#0041a0",on="#ffffff"),
       "dark":dict(bg="#111317",surface="#1d2027",text="#f3f4f6",muted="#c9ccd2",line="#8a909b",accent="#9cc2ff",on="#0a1a33")}
for m,c in modes.items():
    for fg,bg in [("text","bg"),("text","surface"),("muted","bg"),("accent","bg"),("accent","surface"),("on","accent"),("line","bg"),("accent","bg")][:7]:
        print(f"{m:5} {fg:7} on {bg:8} {r(c[fg if fg!='on' else 'on'],c[bg]):5.2f}:1")
