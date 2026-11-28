"""Contrast of every text colour pair in public/css/site.css, light and dark (WCAG 2)."""
def lum(h):
    h = h.lstrip('#'); c = [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
def r(a, b):
    la, lb = sorted((lum(a), lum(b)), reverse=True); return (la + 0.05) / (lb + 0.05)
modes = {
  "light": dict(bg="#f5efe3", deep="#ebe2d0", sheet="#ffffff", text="#1c1712", muted="#4a4137", line="#8a7d6b",
                accent="#0b3f97", on_accent="#ffffff", band="#1c1712", on_band="#f5efe3", band_muted="#d6ccbb", band_accent="#a9c4ff"),
  "dark":  dict(bg="#15120e", deep="#1f1a14", sheet="#fbf8f1", text="#f3ecdf", muted="#cfc4b2", line="#6f6455",
                accent="#a9c4ff", on_accent="#0c1a33", band="#f3ecdf", on_band="#1c1712", band_muted="#4a4137", band_accent="#0b3f97"),
}
pairs = [("text", "bg"), ("text", "deep"), ("muted", "bg"), ("muted", "deep"), ("accent", "bg"), ("accent", "deep"),
         ("on_accent", "accent"), ("on_band", "band"), ("band_muted", "band"), ("band_accent", "band"), ("band", "on_band"), ("line", "bg")]
for m, c in modes.items():
    for fg, bg in pairs:
        print(f"{m:5} {fg:11} on {bg:8} {r(c[fg], c[bg]):5.2f}:1")
# The colour modes' music: yellow on black.
print(f"mode  #ffd60a on #000000 {r('#ffd60a', '#000000'):5.2f}:1")
