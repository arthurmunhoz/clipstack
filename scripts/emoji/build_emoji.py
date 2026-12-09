"""Builds keyword -> emoji tables for the keyboard's suggestion bar from Unicode CLDR annotations.

usage: python3 build_emoji.py <cldr annotations xml> <EmojiPanel.swift> <out.txt> [word list, most frequent first]
Output lines: "keyword<TAB>emoji emoji emoji" (keyword lowercased, accents folded, best emoji first).
"""
import re, sys, unicodedata, xml.etree.ElementTree as ET

src, panel, out = sys.argv[1:4]

def fold(s):
    s = unicodedata.normalize("NFD", s.lower())
    return "".join(c for c in s if unicodedata.category(c) != "Mn")


# Emojis the panel offers, in panel order (roughly most common first); keyed without FE0F.
text = open(panel, encoding="utf-8").read()
order = {}
for block in re.findall(r'split\("""(.*?)"""\)', text, re.S):
    # one grapheme per emoji: split on boundaries the same way Swift does is hard here,
    # so match each panel emoji against CLDR codepoints instead.
    order.setdefault("_blocks", []).append(re.sub(r"\s", "", block))
panel_text = "".join(order.pop("_blocks"))

keywords, names = {}, {}
for a in ET.parse(src).getroot().iter("annotation"):
    cp = a.get("cp")
    if not cp or not a.text:
        continue
    if a.get("type") == "tts":
        names[cp] = a.text.strip()
    else:
        keywords[cp] = [k.strip() for k in a.text.split("|")]

# CLDR drops U+FE0F; find each emoji in the panel allowing it after any character,
# and keep the panel's spelling so it renders as an emoji.
pos, spelled = {}, {}
for cp in keywords:
    m = re.search("".join(re.escape(c) + "️?" for c in cp), panel_text)
    if m and cp:
        pos[cp], spelled[cp] = m.start(), m.group(0)
def panel_form(cp):
    return spelled[cp]

# Very common words ("dia", "good") get an emoji only when one is named exactly that.
lex = [l.split()[0] for l in open(sys.argv[4], encoding="utf-8") if l.strip()][:400] if len(sys.argv) > 4 else []
common = {fold(w) for w in lex}

table = {}
for cp, kws in keywords.items():
    if cp not in pos:
        continue
    name = fold(names.get(cp, ""))
    words = set()
    for k in kws + [names.get(cp, "")]:
        k = fold(k)
        if " " not in k and re.fullmatch(r"[a-z][a-z'-]*", k) and len(k) >= 2:
            words.add(k)
    for w in words:
        exact = name == w
        named = w in name.split()
        table.setdefault(w, []).append((0 if exact else 1 if named else 2, pos[cp], panel_form(cp)))

# Everyday words where the CLDR order picks a less typical emoji first.
FAVORITES = {
    "pt": {"amor": "❤️", "coracao": "❤️", "beijo": "😘", "beijos": "😘", "obrigado": "🙏", "obrigada": "🙏",
           "feliz": "😊", "triste": "😢", "festa": "🎉", "rir": "😂", "kkk": "😂", "haha": "😂", "parabens": "🎉",
           "cachorro": "🐶", "gato": "🐱", "ok": "👍", "legal": "👍", "joia": "👍", "chorar": "😭", "flor": "🌸", "agua": "💧", "sorriso": "😊", "bravo": "😠"},
    "en": {"love": "❤️", "heart": "❤️", "kiss": "😘", "thanks": "🙏", "happy": "😊", "sad": "😢",
           "party": "🎉", "laugh": "😂", "lol": "😂", "haha": "😂", "congrats": "🎉", "dog": "🐶", "cat": "🐱",
           "ok": "👍", "cool": "😎", "cry": "😭", "flower": "🌸", "water": "💧", "home": "🏠", "smile": "😊", "angry": "😠"},
}["en" if "/en." in src or src.endswith("en.xml") else "pt"]
for w, e in FAVORITES.items():
    table.setdefault(w, []).insert(0, (-1, -1, e))

lines = []
for w, cands in sorted(table.items()):
    cands.sort()
    # Generic words (face, animal, symbol…) match too many emojis: keep them only when one is named exactly that.
    if len(cands) > 20 and cands[0][0] > 0:
        continue
    if w in common and cands[0][0] > 0:
        continue
    picks = []
    for c in cands:
        if c[2] not in picks:
            picks.append(c[2])
    lines.append(w + "\t" + " ".join(picks[:3]))
open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print(out, len(lines), "keywords")
