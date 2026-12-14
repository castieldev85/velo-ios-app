# Velo iOS: "Monal" -> "Velo" in tutte le scritte che l'utente vede.
# - codice (Text("..."), NSLocalizedString(...)) e nome della scheda Condividi
# - traduzioni di Monal scaricate dai sottomoduli (chiavi E valori, cosi' restano allineate al codice)
# I link (https://...) e gli identificatori interni (im.monal.*, monal-im.org) non si toccano.
# Si puo' rilanciare: e' idempotente. La build lo esegue dopo il checkout dei sottomoduli.
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "Monal"
URL = re.compile(r"https?://[^\s\")\]]+")
PAROLA = re.compile(r"(?<![/\w.-])Monal(?![\w/-]|\.\w)|(?<![/\w.-])Monal(?=-Servers)")
LETTERALE = re.compile(r'(NSLocalizedString\(@?|Text\(|title: Text\(|message: Text\(|Section\(header: Text\()"((?:[^"\\]|\\.)*)"')


# link alle guide di Monal: tolti (dopo una frase chiusa, o "and make sure to read [..](..)")
GUIDA = "\\[[^\\]]*\\]\\(https://github\\.com/monal-im/Monal/wiki/[^)]*\\)"
LINK_DOPO_FRASE = re.compile(r"(?<=[.!])(?:\\n|\s)*" + GUIDA + r"\.")
LINK_LEGGI = re.compile(r" and make sure to read " + GUIDA)


def sostituisci(testo):
    testo = LINK_LEGGI.sub("", LINK_DOPO_FRASE.sub("", testo))
    pezzi, ultimo = [], 0
    for m in URL.finditer(testo):
        pezzi.append(PAROLA.sub("Velo", testo[ultimo:m.start()]))
        pezzi.append(m.group(0))
        ultimo = m.end()
    pezzi.append(PAROLA.sub("Velo", testo[ultimo:]))
    return "".join(pezzi).replace("Velo's servers", "Velo servers")


def codice():
    cambiati = 0
    for cartella in (ROOT / "Classes", ROOT / "shareSheet-iOS"):
        for f in list(cartella.rglob("*.m")) + list(cartella.rglob("*.swift")):
            if "localization" in f.parts:
                continue
            s = f.read_bytes().decode("utf-8")
            n = LETTERALE.sub(lambda m: m.group(1) + '"' + sostituisci(m.group(2)) + '"', s)
            if n != s:
                f.write_bytes(n.encode("utf-8"))
                cambiati += 1
    plist = ROOT / "shareSheet-iOS" / "Info.plist"
    s = plist.read_bytes().decode("utf-8")
    n = s.replace("<key>CFBundleDisplayName</key>\n\t<string>Monal</string>", "<key>CFBundleDisplayName</key>\n\t<string>Velo</string>")
    if n != s:
        plist.write_bytes(n.encode("utf-8"))
        cambiati += 1
    return cambiati


def traduzioni():
    cambiati = 0
    for base in (ROOT / "localization" / "external", ROOT / "shareSheet-iOS" / "localization" / "external"):
        if not base.exists():
            continue
        for f in base.rglob("*.strings"):
            raw = f.read_bytes()
            enc = "utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8"
            s = raw.decode(enc)
            n = "\n".join(sostituisci(riga) if riga.lstrip().startswith('"') else riga for riga in s.split("\n"))
            if n != s:
                f.write_bytes(n.encode(enc))
                cambiati += 1
    return cambiati


if __name__ == "__main__":
    modo = sys.argv[1] if len(sys.argv) > 1 else "tutto"
    if modo in ("codice", "tutto"):
        print("file di codice cambiati:", codice())
    if modo in ("traduzioni", "tutto"):
        print("file di traduzione cambiati:", traduzioni())
