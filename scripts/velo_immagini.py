# Velo iOS: disegna le immagini dell'app (al posto di quelle di Monal) con la geometria del logo
# della Velo Android (app-chat-xmpp/velo-branding/genera_icone.py, viewport 108).
# Uso: python scripts/velo_immagini.py   (dalla radice del repo)
import json
import math
import shutil
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent / "Monal"
IMG = ROOT / "Images.xcassets"
MED = ROOT / "Media.xcassets"

NAVY = (31, 37, 87, 255)        # #1F2557
VELO = (124, 140, 255, 220)     # #7C8CFF velo sul fumetto
ACCENTO = (124, 140, 255, 255)  # #7C8CFF
ACCENTO_SCURO = (154, 166, 255, 255)
BIANCO = (255, 255, 255, 255)
S = 4  # supercampionamento


def onda(y0, picchi, x0=26, x1=82, ampiezza=4, passi=40):
    pts = []
    for i in range(passi + 1):
        x = x1 - (x1 - x0) * i / passi
        fase = (x1 - x) / (x1 - x0) * picchi
        pts.append((x, y0 + ampiezza * math.sin(fase * 2 * math.pi)))
    return pts


def logo(lato, sfondo=True):
    """Logo Velo completo (quadrato arrotondato blu notte, fumetto, velo, puntini)."""
    n = lato * S
    k = n / 108
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if sfondo:
        d.rounded_rectangle([0, 0, n - 1, n - 1], radius=int(24 * k), fill=NAVY)
    d.rounded_rectangle([28 * k, 32 * k, 80 * k, 72 * k], radius=11 * k, fill=BIANCO)
    d.polygon([(36 * k, 66 * k), (48 * k, 72 * k), (33 * k, 81 * k)], fill=BIANCO)
    sagoma = Image.new("L", img.size, 0)
    ImageDraw.Draw(sagoma).rounded_rectangle([28 * k, 32 * k, 80 * k, 72 * k], radius=11 * k, fill=255)
    velo = Image.new("RGBA", img.size, (0, 0, 0, 0))
    contorno = [(26 * k, 28 * k), (82 * k, 28 * k)] + [(x * k, y * k) for x, y in onda(51, 2)]
    ImageDraw.Draw(velo).polygon(contorno, fill=VELO)
    img = Image.alpha_composite(img, Image.composite(velo, Image.new("RGBA", img.size, (0, 0, 0, 0)), sagoma))
    d = ImageDraw.Draw(img)
    for cx in (43, 54, 65):
        d.ellipse([(cx - 3.2) * k, 59 * k, (cx + 3.2) * k, 65.4 * k], fill=NAVY)
    return img.resize((lato, lato), Image.Resampling.LANCZOS)


def sagoma_fumetto(d, k, ox, oy, colore, buchi=True):
    """Fumetto pieno con i tre puntini bucati (come ic_logo_mono della Android)."""
    d.rounded_rectangle([ox + 28 * k, oy + 32 * k, ox + 80 * k, oy + 72 * k], radius=11 * k, fill=colore)
    d.polygon([(ox + 36 * k, oy + 66 * k), (ox + 48 * k, oy + 72 * k), (ox + 33 * k, oy + 81 * k)], fill=colore)
    if buchi:
        for cx in (43, 54, 65):
            d.ellipse([ox + (cx - 3.2) * k, oy + 59 * k, ox + (cx + 3.2) * k, oy + 65.4 * k], fill=(0, 0, 0, 0))


def mono(lato, colore):
    n = lato * S
    k = n / 60
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    sagoma_fumetto(ImageDraw.Draw(img), k, -24 * k, -26.5 * k, colore)
    return img.resize((lato, lato), Image.Resampling.LANCZOS)


def due_fumetti(lato, colore):
    """Lista contatti vuota: due fumetti che si parlano (il secondo specchiato e piu' chiaro)."""
    n = lato * S
    k = n / 60 * 0.62
    a = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    sagoma_fumetto(ImageDraw.Draw(a), k, -24 * k, -26.5 * k, colore)
    b = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    sagoma_fumetto(ImageDraw.Draw(b), k, -24 * k, -26.5 * k, colore[:3] + (150,))
    b = b.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    img.alpha_composite(b, (int(n * 0.0), int(-n * 0.06)))
    img.alpha_composite(a, (0, int(n * 0.36)))
    return img.resize((lato, lato), Image.Resampling.LANCZOS)


def avatar(lato, tipo):
    """Avatar vuoto: cerchio blu notte con figura bianca (persona, gruppo o canale)."""
    n = lato * S
    img = Image.new("RGBA", (n, n), NAVY)
    d = ImageDraw.Draw(img)
    u = n / 100

    def persona(cx, cy, r, col):
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=col)
        d.rounded_rectangle([cx - 1.9 * r, cy + 1.25 * r, cx + 1.9 * r, cy + 3.6 * r], radius=1.2 * r, fill=col)

    if tipo == "persona":
        persona(50 * u, 38 * u, 14 * u, BIANCO)
    elif tipo == "gruppo":
        persona(30 * u, 44 * u, 9 * u, (200, 206, 255, 255))
        persona(70 * u, 44 * u, 9 * u, (200, 206, 255, 255))
        persona(50 * u, 38 * u, 12 * u, BIANCO)
    else:  # canale: cancelletto
        w = 7 * u
        for x in (40, 60):
            d.line([((x + 3) * u, 24 * u), ((x - 3) * u, 76 * u)], fill=BIANCO, width=int(w))
        for y in (40, 60):
            d.line([(24 * u, y * u), (76 * u, y * u)], fill=BIANCO, width=int(w))
    return img.resize((lato, lato), Image.Resampling.LANCZOS)


def lucchetto(lato, chiuso, colore):
    n = lato * S
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    u = n / 100
    spessore = int(9 * u)
    if chiuso:
        d.arc([28 * u, 8 * u, 72 * u, 56 * u], 180, 360, fill=colore, width=spessore)
        d.line([(28 * u + spessore / 2, 32 * u), (28 * u + spessore / 2, 46 * u)], fill=colore, width=spessore)
        d.line([(72 * u - spessore / 2, 32 * u), (72 * u - spessore / 2, 46 * u)], fill=colore, width=spessore)
    else:
        d.arc([46 * u, 2 * u, 90 * u, 50 * u], 180, 360, fill=colore, width=spessore)
        d.line([(46 * u + spessore / 2, 26 * u), (46 * u + spessore / 2, 46 * u)], fill=colore, width=spessore)
    d.rounded_rectangle([18 * u, 44 * u, 82 * u, 94 * u], radius=10 * u, fill=colore)
    d.ellipse([44 * u, 58 * u, 56 * u, 70 * u], fill=(0, 0, 0, 0))
    d.rectangle([47.5 * u, 66 * u, 52.5 * u, 80 * u], fill=(0, 0, 0, 0))
    return img.resize((lato, lato), Image.Resampling.LANCZOS)


def scrivi_set(cartella, varianti):
    """varianti: lista di (nomefile, immagine, scala, scuro)."""
    cartella.mkdir(parents=True, exist_ok=True)
    for f in cartella.iterdir():
        if f.suffix.lower() in (".png", ".jpg", ".jpeg", ".pdf", ".svg"):
            f.unlink()
    voci = []
    for nome, im, scala, scuro in varianti:
        im.save(cartella / nome)
        v = {"filename": nome, "idiom": "universal", "scale": scala}
        if scuro:
            v["appearances"] = [{"appearance": "luminosity", "value": "dark"}]
        voci.append(v)
    (cartella / "Contents.json").write_bytes((json.dumps({"images": voci, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n").encode("utf-8"))


def set_scale(cartella, nome, disegna, base):
    scrivi_set(cartella, [(f"{nome}@{s}x.png" if s > 1 else f"{nome}.png", disegna(base * s), f"{s}x", False) for s in (1, 2, 3)])


def main():
    # loghi (accesso, registrazione, scelta account, migrazione password)
    for n in ("AppLogo", "AlphaAppLogo"):
        set_scale(IMG / f"{n}.imageset", "velo-logo", logo, 180)
    # logo nella schermata di chiamata di iOS (maschera: conta solo la trasparenza)
    set_scale(IMG / "CallKitLogo.imageset", "velo-callkit", lambda l: mono(l, BIANCO), 40)
    # liste vuote
    set_scale(IMG / "zwahlen/chat.imageset", "velo-chat", lambda l: mono(l, ACCENTO), 220)
    set_scale(IMG / "zwahlen/chat_dark.imageset", "velo-chat-scuro", lambda l: mono(l, ACCENTO_SCURO), 220)
    set_scale(IMG / "zwahlen/friends.imageset", "velo-contatti", lambda l: due_fumetti(l, ACCENTO), 220)
    set_scale(IMG / "zwahlen/friends_dark.imageset", "velo-contatti-scuro", lambda l: due_fumetti(l, ACCENTO_SCURO), 220)
    # schermo senza chat aperta (iPad): logo Velo
    for n in ("park_colors", "park_white_black", "park_black_white"):
        set_scale(IMG / f"zwahlen/{n}.imageset", "velo-segnaposto", logo, 160)
    # avatar vuoti
    set_scale(MED / "noicon.imageset", "velo-avatar", lambda l: avatar(l, "persona"), 100)
    set_scale(MED / "noicon_muc.imageset", "velo-avatar-gruppo", lambda l: avatar(l, "gruppo"), 100)
    set_scale(MED / "noicon_channel.imageset", "velo-avatar-canale", lambda l: avatar(l, "canale"), 100)
    # lucchetti della cifratura
    for n in ("744-locked-received", "744-locked-selected"):
        set_scale(MED / f"ios7/{n}.imageset", "velo-lucchetto", lambda l: lucchetto(l, True, ACCENTO), 26)
    set_scale(MED / "ios7/745-unlocked.imageset", "velo-lucchetto-aperto", lambda l: lucchetto(l, False, (142, 142, 147, 255)), 26)
    # icona dell'app: iOS gia' Velo; le versioni Mac (ancora colomba) e i nomi Monal sostituiti
    ic = IMG / "AppIcon.appiconset"
    ios = ic / "Monal-ios_1024.png"
    if ios.exists():
        ios.rename(ic / "velo-icona-ios-1024.png")
    for f in ("Monal-macos-1024.png", "Monal-macos-512.png"):
        (ic / f).unlink(missing_ok=True)
    logo(1024).save(ic / "velo-icona-mac-1024.png")
    logo(512).save(ic / "velo-icona-mac-512.png")
    cj = (ic / "Contents.json").read_bytes().decode("utf-8")
    cj = cj.replace("Monal-ios_1024.png", "velo-icona-ios-1024.png").replace("Monal-macos-1024.png", "velo-icona-mac-1024.png").replace("Monal-macos-512.png", "velo-icona-mac-512.png")
    (ic / "Contents.json").write_bytes(cj.encode("utf-8"))
    # icone alternative della build Alpha: uguali all'icona Velo
    for n in ("AlphaAppIcon", "AlphaAppIcon-Christmas"):
        dst = IMG / f"{n}.appiconset"
        shutil.rmtree(dst, ignore_errors=True)
        shutil.copytree(IMG / "AppIcon.appiconset", dst)
    # immagini di Monal mai usate
    for p in ("wallpapers", "zwahlen/logo.imageset", "zwahlen/monal.imageset", "incoming-1.imageset"):
        shutil.rmtree(IMG / p, ignore_errors=True)
    print("immagini Velo scritte")


if __name__ == "__main__":
    main()
