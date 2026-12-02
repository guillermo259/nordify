# nordify — look Nordic (paleta Nord) en Xubuntu, sin instalar nada

Dos scripts que usan solo lo que Xubuntu ya trae: tema GTK Nord sobre tu
Adwaita oscuro, panel y escritorio en `#2e3440`, terminal Nord y **marco de
ventana recoloreado al `#2e3440` exacto** (python3 puro, sin Pillow).

## Uso

```bash
git clone https://github.com/USUARIO/nordify.git ~/nordify
cd ~/nordify && bash nordify.sh
```

Cierra sesión y vuelve a entrar (o `xfwm4 --replace &` para el marco).
Es idempotente: repetirlo solo aplica lo que falte.

## Qué hace

| paso | resultado |
|---|---|
| 1 | `~/.themes/Nordic-XFCE`: tema GTK3 Nord encima de tu Adwaita oscuro |
| 2 | copia un tema xfwm4 oscuro ya instalado y lo recolorea a `#2e3440` exacto |
| 3 | esquema de colores Nord para `xfce4-terminal` |
| 4 | xfconf: tema GTK, tema de ventana, panel sólido, escritorio sólido, fuente |
| 5 | lista los iconos instalados (no los cambia, no hay Nord nativo) |

## Requisitos

XFCE con `xfconf-query`, `python3` (viene de serie), `bash` y coreutils.
No usa `sudo` y no instala paquetes.

## Copias de seguridad

- `~/.nordify-backups/<fecha>/` con `MANIFEST.txt` (origen → copia) de cada
  archivo existente que se modifique.
- `~/.themes/Nordic-XFCE/xfwm4.orig`: assets originales del marco, una sola vez.

Restaurar el marco:

```bash
rm -rf ~/.themes/Nordic-XFCE/xfwm4
mv ~/.themes/Nordic-XFCE/xfwm4.orig ~/.themes/Nordic-XFCE/xfwm4
```

## Queda a tu decisión

- **Iconos**: no existe un tema de iconos Nord nativo; usa Adwaita o
  elementary-xfce-dark, o instala Papirus-Nord / Zafiro.
- **Fuente**: si no tienes Noto Sans, elige DejaVu Sans o Cantarell 10 en
  Apariencia → Fuentes.
- **Terminal**: activa el esquema Nord en Preferencias → Colores → Preajustes.

## Uso por separado

```bash
python3 nordify-xfwm4.py --dry-run   # ver qué haría con el marco
python3 nordify-xfwm4.py             # recolorear solo el marco
```
