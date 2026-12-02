#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
nordify-xfwm4.py - deja el marco de ventana xfwm4 en Nord exacto, sin descargar temas.

Recolorea en el sitio los PNG y XPM del tema xfwm4:
  * estructurales (title-, top-, bottom-, left-, right-)  -> fondo plano #2e3440
  * botones (close-, maximize-, hide-, shade-, stick-, menu-) -> glifo #d8dee9
    conservando el canal alfa (antialiasing incluido)

Solo librería estándar: zlib, struct, argparse, os, re, shutil, sys, pathlib.

Uso:
    python3 nordify-xfwm4.py                  # ~/.themes/Nordic-XFCE/xfwm4
    python3 nordify-xfwm4.py --dry-run        # enseña qué haría, sin escribir
    python3 nordify-xfwm4.py --theme-dir ~/.themes/Otro/xfwm4 \
        --bg '#2e3440' --fg '#d8dee9' --inactive-fg '#4c566a'

Antes de tocar nada guarda una copia única del directorio en <tema>.orig
(restaurar: rm -rf xfwm4 && mv xfwm4.orig xfwm4). Es idempotente: repetirlo
deja los mismos bytes. Después recarga el WM: xfwm4 --replace & o cerrar sesión.
"""

import argparse
import os
import re
import shutil
import struct
import sys
import zlib
from pathlib import Path

PNG_SIG = b"\x89PNG\r\n\x1a\n"
CHANNELS = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}  # gris, RGB, paleta, gris+alfa, RGBA
STRUCT_PREFIX = ("title", "top", "bottom", "left", "right")
BUTTON_PREFIX = ("close", "maximize", "hide", "shade", "stick", "menu", "toggled")


class PngError(Exception):
    """PNG que no sabemos leer."""


# ── colores ───────────────────────────────────────────────────────────────────
def parse_color(texto):
    t = texto.strip().lstrip("#")
    if not re.fullmatch(r"[0-9a-fA-F]{6}", t):
        raise SystemExit("color inválida: %r (usa #rrggbb)" % texto)
    return tuple(int(t[i:i + 2], 16) for i in (0, 2, 4))


def hexcolor(rgb):
    return "#%02x%02x%02x" % rgb


# ── lectura de PNG ────────────────────────────────────────────────────────────
def _chunks(blob):
    if blob[:8] != PNG_SIG:
        raise PngError("no es un PNG")
    pos = 8
    while pos + 8 <= len(blob):
        largo = struct.unpack(">I", blob[pos:pos + 4])[0]
        tipo = blob[pos + 4:pos + 8]
        yield tipo, blob[pos + 8:pos + 8 + largo]
        pos += 12 + largo
        if tipo == b"IEND":
            return


def _unfilter(raw, alto, stride, bpp):
    """Deshace los filtros por línea (0 ninguno, 1 sub, 2 up, 3 average, 4 paeth)."""
    lineas = []
    previa = bytearray(stride)
    p = 0
    for _ in range(alto):
        filtro = raw[p]
        p += 1
        fila = bytearray(raw[p:p + stride])
        p += stride
        if filtro == 1:
            for i in range(bpp, stride):
                fila[i] = (fila[i] + fila[i - bpp]) & 0xFF
        elif filtro == 2:
            for i in range(stride):
                fila[i] = (fila[i] + previa[i]) & 0xFF
        elif filtro == 3:
            for i in range(stride):
                izq = fila[i - bpp] if i >= bpp else 0
                fila[i] = (fila[i] + ((izq + previa[i]) >> 1)) & 0xFF
        elif filtro == 4:
            for i in range(stride):
                a = fila[i - bpp] if i >= bpp else 0
                b = previa[i]
                c = previa[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pred = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                fila[i] = (fila[i] + pred) & 0xFF
        elif filtro != 0:
            raise PngError("filtro PNG %d desconocido" % filtro)
        lineas.append(fila)
        previa = fila
    return lineas


def _muestras(fila, ancho, canales, prof):
    """Valores por píxel tal cual: índices de paleta y gris sin escalar (se
    escalan al usarlos), y de los 16 bits solo el byte alto."""
    n = ancho * canales
    if prof == 8:
        return list(fila[:n])
    if prof == 16:
        return [fila[2 * i] for i in range(n)]
    tope = (1 << prof) - 1  # 1, 2 o 4 bits: solo con un canal
    return [(fila[(i * prof) // 8] >> (8 - prof - (i * prof) % 8)) & tope
            for i in range(n)]


def read_png(blob):
    """Devuelve (ancho, alto, bytearray RGBA)."""
    ihdr = plte = trns = None
    idat = []
    for tipo, cuerpo in _chunks(blob):
        if tipo == b"IHDR":
            ihdr = cuerpo
        elif tipo == b"PLTE":
            plte = cuerpo
        elif tipo == b"tRNS":
            trns = cuerpo
        elif tipo == b"IDAT":
            idat.append(cuerpo)
    if ihdr is None or not idat:
        raise PngError("PNG incompleto (sin IHDR o IDAT)")
    ancho, alto, prof, ctype, comp, filt, inter = struct.unpack(">IIBBBBB", ihdr[:13])
    if comp or filt:
        raise PngError("compresión/filtro PNG no estándar")
    if inter:
        raise PngError("PNG entrelazado no soportado")
    if ctype not in CHANNELS:
        raise PngError("tipo de color PNG %d no soportado" % ctype)
    if prof not in (1, 2, 4, 8, 16):
        raise PngError("profundidad PNG %d no soportada" % prof)
    if ctype in (2, 4, 6) and prof < 8:
        raise PngError("profundidad %d inválida para tipo %d" % (prof, ctype))

    canales = CHANNELS[ctype]
    stride = (ancho * canales * prof + 7) // 8
    bpp = max(1, (canales * prof) // 8)
    raw = zlib.decompress(b"".join(idat))
    if len(raw) < alto * (stride + 1):
        raise PngError("datos de imagen truncados (%d de %d bytes)"
                       % (len(raw), alto * (stride + 1)))

    clave_gris = struct.unpack(">H", trns[:2])[0] if (trns and ctype == 0) else None
    clave_rgb = struct.unpack(">HHH", trns[:6]) if (trns and ctype == 2) else None

    salida = bytearray(ancho * alto * 4)
    o = 0
    for fila in _unfilter(raw, alto, stride, bpp):
        vals = _muestras(fila, ancho, canales, prof)
        for x in range(ancho):
            if ctype == 3:
                idx = vals[x]
                if plte is None or idx * 3 + 2 >= len(plte):
                    raise PngError("índice de paleta fuera de rango")
                r, g, b = plte[idx * 3:idx * 3 + 3]
                a = trns[idx] if (trns and idx < len(trns)) else 255
            elif ctype == 0:
                v = vals[x]
                if prof < 8:
                    v = v * 255 // ((1 << prof) - 1)
                r = g = b = v
                a = 0 if (clave_gris is not None and vals[x] == clave_gris) else 255
            elif ctype == 4:
                r = g = b = vals[2 * x]
                a = vals[2 * x + 1]
            elif ctype == 2:
                r, g, b = vals[3 * x:3 * x + 3]
                a = 0 if (clave_rgb and tuple(vals[3 * x:3 * x + 3]) == clave_rgb) else 255
            else:
                r, g, b, a = vals[4 * x:4 * x + 4]
            salida[o:o + 4] = bytes((r, g, b, a))
            o += 4
    return ancho, alto, salida


# ── escritura de PNG ──────────────────────────────────────────────────────────
def _chunk(tipo, cuerpo):
    return (struct.pack(">I", len(cuerpo)) + tipo + cuerpo
            + struct.pack(">I", zlib.crc32(tipo + cuerpo) & 0xFFFFFFFF))


def write_png(ancho, alto, rgba):
    stride = ancho * 4
    raw = bytearray()
    for y in range(alto):
        raw.append(0)  # sin filtro: suficiente y determinista
        raw += rgba[y * stride:(y + 1) * stride]
    return (PNG_SIG
            + _chunk(b"IHDR", struct.pack(">IIBBBBB", ancho, alto, 8, 6, 0, 0, 0))
            + _chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + _chunk(b"IEND", b""))


def pintar(rgba, color):
    """Repinta cada píxel visible con `color`, dejando intacto el canal alfa."""
    px = bytearray(rgba)
    for i in range(0, len(px), 4):
        if px[i + 3]:
            px[i:i + 3] = bytes(color)
    return px


# ── XPM ───────────────────────────────────────────────────────────────────────
def recolor_xpm(texto, hexnuevo):
    """Recolorea la clave 'c' de la tabla de colores; las filas no se tocan."""
    lineas = texto.splitlines(keepends=True)
    idx = next((i for i, l in enumerate(lineas) if '"' in l), None)
    if idx is None:
        raise ValueError("XPM sin cabecera")
    cab = re.search(r'"([^"]*)"', lineas[idx]).group(1).split()
    if len(cab) < 4:
        raise ValueError("cabecera XPM inválida")
    ncol, cpp = int(cab[2]), int(cab[3])

    cambios = 0
    hechos = 0
    j = idx + 1
    while hechos < ncol and j < len(lineas):
        m = re.search(r'"([^"]*)"', lineas[j])
        if not m:
            j += 1
            continue
        defn = m.group(1)
        chars, resto = defn[:cpp], defn[cpp:]
        nuevo = resto if "None" in resto else \
            re.sub(r"\bc\s+\S+", "c " + hexnuevo, resto, count=1)
        if nuevo != resto:
            lineas[j] = lineas[j].replace(defn, chars + nuevo, 1)
            cambios += 1
        hechos += 1
        j += 1
    return "".join(lineas), cambios


# ── clasificación y ficheros ─────────────────────────────────────────────────
def clasificar(nombre):
    primero = nombre.rsplit(".", 1)[0].split("-")[0]
    if primero in STRUCT_PREFIX:
        return "fondo"
    if primero in BUTTON_PREFIX:
        return "glifo"
    return None


def _escribir(ruta, datos, modo):
    tmp = ruta.with_name(ruta.name + ".nordify.tmp")
    tmp.write_bytes(datos)
    os.chmod(tmp, modo)
    os.replace(tmp, ruta)


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Recolorea los PNG/XPM de un tema xfwm4 a la paleta Nord.")
    ap.add_argument("--theme-dir", default=str(Path.home() / ".themes" / "Nordic-XFCE" / "xfwm4"),
                    help="directorio xfwm4 a recolorear")
    ap.add_argument("--bg", default="#2e3440", help="fondo de la barra (por defecto #2e3440)")
    ap.add_argument("--fg", default="#d8dee9", help="color de los botones (por defecto #d8dee9)")
    ap.add_argument("--inactive-bg", default=None,
                    help="fondo sin foco (por defecto, igual que --bg)")
    ap.add_argument("--inactive-fg", default="#4c566a",
                    help="botones sin foco (por defecto #4c566a)")
    ap.add_argument("--no-backup", action="store_true", help="no crear <tema>.orig")
    ap.add_argument("--dry-run", action="store_true", help="no escribir nada")
    a = ap.parse_args(argv)

    carpeta = Path(a.theme_dir).expanduser()
    if not carpeta.is_dir():
        raise SystemExit("no existe el directorio: %s" % carpeta)

    bg = parse_color(a.bg)
    fg = parse_color(a.fg)
    ibg = parse_color(a.inactive_bg) if a.inactive_bg else bg
    ifg = parse_color(a.inactive_fg)

    imagenes = sorted(p for p in carpeta.iterdir()
                      if p.is_file() and p.suffix.lower() in (".png", ".xpm"))
    if not imagenes:
        raise SystemExit("no hay PNG/XPM en %s" % carpeta)

    respaldo = carpeta.with_name(carpeta.name + ".orig")
    if not (a.no_backup or a.dry_run):
        if respaldo.exists():
            print("copia de seguridad: %s (ya existía, no la toco)" % respaldo)
        else:
            shutil.copytree(carpeta, respaldo)
            print("copia de seguridad: %s" % respaldo)

    print("tema: %s" % carpeta)
    print("fondo %s · botones %s · sin foco %s / %s\n"
          % (hexcolor(bg), hexcolor(fg), hexcolor(ibg), hexcolor(ifg)))

    hechos = omitidos = 0
    for ruta in imagenes:
        modo = clasificar(ruta.name)
        if modo is None:
            omitidos += 1
            print("  %-28s omitido (no es título, marco ni botón)" % ruta.name)
            continue
        inactivo = "-inactive" in ruta.name
        color = (ibg if inactivo else bg) if modo == "fondo" else (ifg if inactivo else fg)

        try:
            if ruta.suffix.lower() == ".png":
                ancho, alto, rgba = read_png(ruta.read_bytes())
                # Un botón opaco no tiene glifo separable: lo dejamos como está.
                if modo == "glifo" and min(rgba[3::4]) == 255:
                    omitidos += 1
                    print("  %-28s omitido (botón opaco: no se separa glifo de fondo)" % ruta.name)
                    continue
                datos = write_png(ancho, alto, pintar(rgba, color))
                detalle = "%dx%d" % (ancho, alto)
            else:
                texto = ruta.read_text(encoding="utf-8", errors="surrogateescape")
                nuevo, cambios = recolor_xpm(texto, hexcolor(color))
                if cambios == 0:
                    omitidos += 1
                    print("  %-28s omitido (sin colores que cambiar)" % ruta.name)
                    continue
                datos = nuevo.encode("utf-8", errors="surrogateescape")
                detalle = "%d color(es)" % cambios
        except (PngError, ValueError, OSError) as exc:
            omitidos += 1
            print("  %-28s omitido (%s)" % (ruta.name, exc))
            continue

        if not a.dry_run:
            _escribir(ruta, datos, ruta.stat().st_mode & 0o777)
        hechos += 1
        print("  %-28s %s -> %s  %s%s"
              % (ruta.name, modo, hexcolor(color), detalle,
                 "  (simulado)" if a.dry_run else ""))

    print("\n%d recoloreado(s), %d omitido(s)%s"
          % (hechos, omitidos, " — modo simulación, nada escrito" if a.dry_run else ""))
    if not a.dry_run:
        print("recarga el gestor de ventanas: xfwm4 --replace &   (o cierra sesión)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
