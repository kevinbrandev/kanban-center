"""Genera icono_kanban.png (1024 px), el ícono de Kanban Center: cuadro redondeado de macOS en gris claro
y tres columnas de kanban con tarjetas de colores.
Uso: python3 hacer_icono.py [salida.png]   (necesita Pillow: pip install pillow)"""
import math
import sys

from PIL import Image, ImageDraw, ImageFilter

K = 4                      # se dibuja a 4x y se reduce, para bordes suaves
L = 1024 * K
MARGEN, LADO = 100 * K, 824 * K   # rejilla de íconos de macOS: cuerpo de 824 px centrado


def squircle(x0, y0, lado, n=5.0, pasos=720):
    r = lado / 2
    cx, cy = x0 + r, y0 + r
    pts = []
    for i in range(pasos):
        t = 2 * math.pi * i / pasos
        c, s = math.cos(t), math.sin(t)
        pts.append((cx + r * math.copysign(abs(c) ** (2 / n), c), cy + r * math.copysign(abs(s) ** (2 / n), s)))
    return pts


def degradado(colores, tam, angulo=45):
    """Degradado lineal de varios colores en diagonal."""
    lut = []
    for i in range(256):
        f = i / 255 * (len(colores) - 1)
        a, b = colores[int(f)], colores[min(int(f) + 1, len(colores) - 1)]
        t = f - int(f)
        lut.append(tuple(round(a[k] + (b[k] - a[k]) * t) for k in range(3)))
    base = Image.linear_gradient("L").resize((tam * 2, tam * 2)).rotate(angulo, resample=Image.BICUBIC)
    base = base.crop((tam // 2, tam // 2, tam // 2 + tam, tam // 2 + tam))
    return Image.merge("RGB", [base.point([c[k] for c in lut]) for k in range(3)])


lienzo = Image.new("RGBA", (L, L), (0, 0, 0, 0))

# sombra suave bajo el cuerpo
sombra = Image.new("L", (L, L), 0)
ImageDraw.Draw(sombra).polygon(squircle(MARGEN, MARGEN + 14 * K, LADO), fill=70)
sombra = sombra.filter(ImageFilter.GaussianBlur(18 * K))
lienzo.paste((0, 0, 0, 255), (0, 0), sombra)

# cuerpo con degradado y un brillo arriba
mascara = Image.new("L", (L, L), 0)
ImageDraw.Draw(mascara).polygon(squircle(MARGEN, MARGEN, LADO), fill=255)
fondo = degradado([(248, 248, 250), (232, 232, 236), (214, 214, 220)], L, angulo=20)
brillo = Image.new("L", (L, L), 0)
ImageDraw.Draw(brillo).ellipse([-L * 0.2, -L * 0.75, L * 1.2, L * 0.42], fill=46)
brillo = brillo.filter(ImageFilter.GaussianBlur(60 * K))
fondo.paste((255, 255, 255), (0, 0), brillo)
lienzo.paste(fondo, (0, 0), mascara)

capa = Image.new("RGBA", (L, L), (0, 0, 0, 0))
d = ImageDraw.Draw(capa)
ANCHO, SEP, ARRIBA = 196, 34, 252
x = (1024 - (3 * ANCHO + 2 * SEP)) / 2
COLUMNAS = [  # (alto, colores de las tarjetas)
    (520, [(34, 211, 238), (250, 204, 21), (52, 211, 153)]),
    (520, [(251, 146, 60), (34, 211, 238)]),
    (520, [(52, 211, 153)]),
]
tarjetas = []
for alto, colores in COLUMNAS:
    d.rounded_rectangle([x * K, ARRIBA * K, (x + ANCHO) * K, (ARRIBA + alto) * K], radius=40 * K,
                        fill=(255, 255, 255, 200), outline=(196, 196, 204, 255), width=4 * K)
    for i, c in enumerate(colores):
        y = ARRIBA + 26 + i * 112
        tarjetas.append(((x + 22, y, x + ANCHO - 22, y + 90), c))
    x += ANCHO + SEP

# sombra de las tarjetas y luego las tarjetas
s = Image.new("L", (L, L), 0)
for (x0, y0, x1, y1), _ in tarjetas:
    ImageDraw.Draw(s).rounded_rectangle([x0 * K, (y0 + 8) * K, x1 * K, (y1 + 8) * K], radius=20 * K, fill=70)
s = s.filter(ImageFilter.GaussianBlur(9 * K))
capa.paste((60, 60, 80, 255), (0, 0), s)
d = ImageDraw.Draw(capa)
for (x0, y0, x1, y1), c in tarjetas:
    d.rounded_rectangle([x0 * K, y0 * K, x1 * K, y1 * K], radius=20 * K, fill=c + (255,))
    d.rounded_rectangle([(x0 + 18) * K, (y0 + 24) * K, (x1 - 40) * K, (y0 + 38) * K], radius=7 * K, fill=(255, 255, 255, 235))
    d.rounded_rectangle([(x0 + 18) * K, (y0 + 52) * K, (x1 - 78) * K, (y0 + 64) * K], radius=6 * K, fill=(255, 255, 255, 170))
lienzo = Image.alpha_composite(lienzo, Image.composite(capa, Image.new("RGBA", (L, L), (0, 0, 0, 0)), mascara))

lienzo.resize((1024, 1024), Image.LANCZOS).save(sys.argv[1] if len(sys.argv) > 1 else "icono_kanban.png")
