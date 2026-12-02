#!/usr/bin/env bash
#
# nordify.sh - look "Nordic" (paleta Nord) en Xubuntu, sin instalar nada.
#
#   bash nordify.sh
#
# Todo se escribe dentro de tu $HOME (~/.themes, ~/.local/share, xfconf).
# El marco en #2e3440 exacto lo hace nordify-xfwm4.py, que debe estar junto a
# este script; si no está, lo dice y sigue con el resto.
# Es idempotente: puedes ejecutarlo las veces que quieras; solo escribe lo que
# falte o haya cambiado, y antes de modificar un archivo existente guarda copia
# en ~/.nordify-backups/<fecha>/ con un MANIFEST.txt de origen -> copia.
#
# NO lo ejecutes con sudo: el tema debe quedar en tu usuario.
#
set -euo pipefail

# ── Paleta Nord ──────────────────────────────────────────────────────────────
# Polar Night: nord0..nord3   Snow Storm: nord4..nord6
# Frost: nord7..nord10        Aurora: nord11..nord15
BG="#2e3440"; BG_ALT="#3b4252"; BG_ELV="#434c5e"; BG_MUTED="#4c566a"
FG="#d8dee9"; FG_HI="#eceff4"; ACCENT="#88c0d0"; ACCENT2="#8fbcbb"

THEME="Nordic-XFCE"
THEME_DIR="$HOME/.themes/$THEME"
TERM_SCHEME="$HOME/.local/share/xfce4/terminal/colorschemes/nord.theme"
XFCE_XML_DIR="$HOME/.config/xfce4/xfconf/xfce-perchannel-xml"
THEME_DIRS=("$HOME/.themes" "$HOME/.local/share/themes" /usr/share/themes /usr/local/share/themes)
ICON_DIRS=("$HOME/.icons" "$HOME/.local/share/icons" /usr/share/icons /usr/local/share/icons)
XFWM4_PY="$(dirname -- "${BASH_SOURCE[0]:-$0}")/nordify-xfwm4.py"

CHANGED=0
BACKUP_ROOT=""
PENDING=""

# ── Salida ───────────────────────────────────────────────────────────────────
if [ -t 1 ]; then
  C_H=$'\033[1;36m'; C_OK=$'\033[32m'; C_NO=$'\033[33m'; C_ER=$'\033[31m'; C_0=$'\033[0m'
else
  C_H=; C_OK=; C_NO=; C_ER=; C_0=
fi
step() { printf '\n%s==> %s%s\n' "$C_H" "$*" "$C_0"; }
ok()   { printf '  %s+\033[0m %s\n' "$C_OK" "$*"; }
noop() { printf '    = %s\n' "$*"; }
warn() { printf '  %s!%s %s\n' "$C_NO" "$C_0" "$*"; }
die()  { printf '%sERROR:%s %s\n' "$C_ER" "$C_0" "$*" >&2; exit 1; }
note() { PENDING="${PENDING}  - $*"$'\n'; }
pretty() { case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '%s' "$1" ;; esac; }

# ── Copias de seguridad y escritura de archivos ──────────────────────────────
backup_path() {
  local src="$1" dest
  [ -e "$src" ] || return 0
  if [ -z "$BACKUP_ROOT" ]; then
    BACKUP_ROOT="$HOME/.nordify-backups/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BACKUP_ROOT"
  fi
  dest="$BACKUP_ROOT$src"
  [ -e "$dest" ] && return 0
  mkdir -p "$(dirname "$dest")"
  cp -a "$src" "$dest"
  printf '%s\t%s\n' "$src" "$dest" >> "$BACKUP_ROOT/MANIFEST.txt"
}

# Escribe $1 con el contenido de stdin. Si ya es idéntico, no toca nada.
install_content() {
  local dest="$1" tmp
  tmp="$(mktemp)"
  cat > "$tmp"
  if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
    rm -f "$tmp"; noop "$(pretty "$dest") (sin cambios)"; return 0
  fi
  backup_path "$dest"
  mkdir -p "$(dirname "$dest")"
  install -m 0644 "$tmp" "$dest"
  rm -f "$tmp"
  CHANGED=$((CHANGED + 1))
  ok "escrito $(pretty "$dest")"
}

# Ajusta clave=valor en un archivo tipo themerc (crea la clave si falta,
# descomenta si estaba comentada y no duplica).
set_key() {
  local f="$1" k="$2" v="$3" t cur
  cur="$(awk -v k="$k" 'index($0, k "=") == 1 { sub(/^[^=]*=/, ""); print; exit }' "$f")"
  if [ "$cur" = "$v" ]; then noop "$k=$v (sin cambios)"; return 0; fi
  backup_path "$f"
  t="$f.nordify.tmp"
  awk -v k="$k" -v v="$v" '
    { if ($0 ~ "^#?[[:space:]]*" k "=") { if (!done) { print k "=" v; done = 1 } next }
      print }
    END { if (!done) print k "=" v }
  ' "$f" > "$t"
  install -m 0644 "$t" "$f"
  rm -f "$t"
  CHANGED=$((CHANGED + 1))
  ok "$(basename "$f"): $k=$v"
}

# ── xfconf ───────────────────────────────────────────────────────────────────
HAVE_XFCONF=0
command -v xfconf-query >/dev/null 2>&1 && HAVE_XFCONF=1

xf_get() { xfconf-query -c "$1" -p "$2" 2>/dev/null || true; }
xf_exists() { xfconf-query -c "$1" -p "$2" >/dev/null 2>&1; }

# Normaliza una lista de números ("0.950000" == "0.95", coma decimal incluida).
norm_nums() {
  tr ',' '.' | tr '\n' ' ' | LC_ALL=C awk '{ for (i = 1; i <= NF; i++) printf "%s%s", (i > 1 ? " " : ""), $i + 0; print "" }'
}

# xfset <canal> <propiedad> <tipo> <valor...>
#   tipo: string | int | uint | double   (con double, varios valores = array)
# Escribe solo si difiere; los arrays se comparan normalizados numéricamente.
xfset() {
  local ch="$1" prop="$2" type="$3" v shown="" cur want args=()
  shift 3
  for v in "$@"; do
    shown="${shown:+$shown,}$v"
    args+=(-t "$type" -s "$v")
  done
  if [ "$type" = double ]; then
    cur="$(xf_get "$ch" "$prop" | norm_nums)"
    want="$(printf '%s\n' "${shown//,/ }" | norm_nums)"
  else
    cur="$(xf_get "$ch" "$prop")"; want="$shown"
  fi
  [ "$#" -gt 1 ] && shown="[$shown]"
  if [ "$cur" = "$want" ]; then noop "$prop = $shown"; return 0; fi
  backup_path "$XFCE_XML_DIR/$ch.xml"
  xf_exists "$ch" "$prop" || args=(-n "${args[@]}")
  xfconf-query -c "$ch" -p "$prop" "${args[@]}" || { warn "no pude escribir $prop"; return 0; }
  CHANGED=$((CHANGED + 1)); ok "$prop = $shown"
}

# Contenedores de un canal que tengan propiedades:
#   xf_units xfce4-panel '/panels/panel-[0-9][0-9]*'  ->  /panels/panel-1
xf_units() {
  xfconf-query -c "$1" -l 2>/dev/null \
    | sed -n "s#^[[:space:]]*\($2\)/.*#\1#p" | sort -u || true
}

# ── Detección de temas ───────────────────────────────────────────────────────
# Primer archivo que encaje con el patrón, en orden de prioridad de THEME_DIRS.
find_theme_file() {
  local base p
  for base in "${THEME_DIRS[@]}"; do
    for p in "$base"/$1; do [ -f "$p" ] && { printf '%s\n' "$p"; return 0; }; done
  done
  return 1
}

# Nombres de los directorios que contienen el patrón, en las bases indicadas.
list_names() {
  local pat="$1" base d
  shift
  for base in "$@"; do
    for d in "$base"/$pat; do [ -e "$d" ] && basename "$(dirname "$d")"; done
  done | sort -u
}

# Huella del contenido de un directorio: sirve para saber si algo cambió.
firma() { ( cd "$1" && find . -type f -print0 | sort -z | xargs -0 md5sum ); }

# ── 0. Comprobaciones ────────────────────────────────────────────────────────
step "Comprobaciones previas"

[ "${EUID:-$(id -u)}" -eq 0 ] && die "ejecútalo como tu usuario normal, sin sudo (el tema va a tu ~)."
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || die "no puedo determinar \$HOME."
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || warn "sin sesión gráfica detectada; los cambios se aplicarán al entrar."
ok "usuario $(id -un), HOME=$HOME"

if [ "$HAVE_XFCONF" -eq 1 ]; then
  ok "xfconf-query disponible (sesión XFCE)"
else
  warn "no encuentro xfconf-query: escribiré los archivos, pero no podré activar el tema"
  note "Activa el tema a mano: Ajustes -> Apariencia -> Nordic-XFCE, y Gestor de ventanas -> Nordic-XFCE."
fi

ADW_CSS="$(find_theme_file Adwaita/gtk-3.0/gtk-dark.css || find_theme_file Adwaita-dark/gtk-3.0/gtk.css)" \
  || die "no encuentro Adwaita oscuro (gtk-dark.css) en /usr/share/themes; sin él no hay base oscura."
ok "base oscura: $ADW_CSS"

# ── 1. Tema GTK3 ─────────────────────────────────────────────────────────────
step "Tema GTK3 $THEME (Nord sobre Adwaita oscuro)"

install_content "$THEME_DIR/index.theme" <<'EOF'
[Desktop Entry]
Type=X-GNOME-Metatheme
Name=Nordic-XFCE
Comment=Nord palette sobre Adwaita oscuro (generado por nordify.sh)
Encoding=UTF-8

[X-GNOME-Metatheme]
GtkTheme=Nordic-XFCE
IconTheme=Adwaita
CursorTheme=Adwaita
EOF

install_content "$THEME_DIR/gtk-3.0/gtk.css" <<EOF
/* Nordic-XFCE - paleta Nord encima de Adwaita oscuro.
   Generado por nordify.sh; si lo editas a mano, nordify.sh lo respeta
   solo mientras el contenido cambie por completo (si no, lo reescribe). */
@import url("$ADW_CSS");

@define-color theme_bg_color            $BG;
@define-color theme_fg_color            $FG;
@define-color theme_base_color          $BG;
@define-color theme_text_color          $FG;
@define-color theme_selected_bg_color   $ACCENT;
@define-color theme_selected_fg_color   $BG;
@define-color insensitive_bg_color      $BG_ALT;
@define-color insensitive_fg_color      $BG_MUTED;
@define-color insensitive_base_color    $BG_ALT;
@define-color theme_unfocused_bg_color  $BG_ALT;
@define-color theme_unfocused_fg_color  $FG;
@define-color theme_unfocused_base_color $BG_ALT;
@define-color theme_unfocused_text_color $FG;
@define-color theme_unfocused_selected_bg_color $ACCENT;
@define-color theme_unfocused_selected_fg_color $BG;
@define-color borders                   $BG_ELV;
@define-color unfocused_borders         $BG_ALT;
@define-color content_view_bg           $BG;
@define-color wm_title                  $FG;
@define-color wm_unfocused_title        $BG_MUTED;
@define-color wm_highlight              rgba(236,239,244,0.10);
@define-color error_color               #bf616a;
@define-color warning_color             #ebcb8b;
@define-color success_color             #a3be8c;

/* Adwaita compila parte de su acento como literal: estos remates lo cubren */
selection, .view:selected, iconview:selected, flowboxchild:selected {
  background-color: $ACCENT; color: $BG;
}
button.suggested-action {
  background-image: none; background-color: $ACCENT;
  color: $BG; border-color: $ACCENT;
}
button.suggested-action:hover { background-color: $ACCENT2; }
check:checked, radio:checked {
  background-image: none; background-color: $ACCENT;
  color: $BG; border-color: $ACCENT;
}
switch:checked { background-color: $ACCENT; border-color: $ACCENT; }
switch:checked slider { background-color: $FG_HI; }
progressbar progress { background-color: $ACCENT; }
scale highlight { background-color: $ACCENT; }
scale slider { background-color: $FG_HI; border-color: $BG_MUTED; }
headerbar, .titlebar {
  background-image: none; background-color: $BG_ALT;
  color: $FG; border-color: $BG;
}
headerbar:backdrop { background-color: $BG; color: $BG_MUTED; }
menubar, .menubar, toolbar { background-color: $BG; }
tooltip { background-color: $BG_ALT; color: $FG; border-color: $BG_ELV; }
notebook > header > tabs > tab:checked { border-color: $ACCENT; }
EOF

# ── 2. Marco de ventana (xfwm4) ──────────────────────────────────────────────
step "Marco de ventana xfwm4"

if [ -d "$THEME_DIR/xfwm4" ]; then
  ok "ya existe $THEME_DIR/xfwm4 (no lo sobrescribo, conservo tus ajustes)"
else
  # xfwm4 pinta con imágenes: partimos de un tema oscuro ya instalado.
  SRC_XFWM=""
  for name in Kokodi Moheli Daloa Greybird-dark; do
    SRC_XFWM="$(find_theme_file "$name/xfwm4/themerc" || true)"
    if [ -n "$SRC_XFWM" ]; then SRC_XFWM="${SRC_XFWM%/themerc}"; break; fi
  done
  if [ -n "$SRC_XFWM" ]; then
    mkdir -p "$THEME_DIR"
    cp -a "$SRC_XFWM" "$THEME_DIR/xfwm4"
    CHANGED=$((CHANGED + 1))
    ok "copiado de $SRC_XFWM"
  else
    warn "no encontré ningún tema xfwm4 utilizable"
    note "Marco de ventana: elige uno a mano en Gestor de ventanas -> Estilo. Disponibles: $(list_names '*/xfwm4' "${THEME_DIRS[@]}" | tr '\n' ' ')"
  fi
fi

# Recolorea los assets a #2e3440 exacto con nordify-xfwm4.py (si está al lado).
if [ -d "$THEME_DIR/xfwm4" ]; then
  if [ ! -f "$XFWM4_PY" ]; then
    warn "no encuentro nordify-xfwm4.py junto a este script"
    note "Marco: pon nordify-xfwm4.py al lado de nordify.sh y repite; mientras, el marco conserva el color del tema base."
  elif ! command -v python3 >/dev/null 2>&1; then
    warn "no hay python3: no puedo recolorear el marco"
    note "Marco: instala python3 y repite, o lánzalo a mano: python3 nordify-xfwm4.py --theme-dir $(pretty "$THEME_DIR/xfwm4")"
  else
    antes="$(firma "$THEME_DIR/xfwm4")"
    if salida="$(python3 "$XFWM4_PY" --theme-dir "$THEME_DIR/xfwm4" 2>&1)"; then
      if [ "$(firma "$THEME_DIR/xfwm4")" = "$antes" ]; then
        noop "assets del marco ya estaban en #2e3440"
      else
        leidos="$(printf '%s\n' "$salida" | awk '/recoloreado\(s\)/ { print $1 " " $3; exit }')"
        [ -n "$leidos" ] || leidos="? ?"
        CHANGED=$((CHANGED + 1))
        ok "marco recoloreado a #2e3440 (${leidos%% *} assets, ${leidos##* } omitido(s))"
        printf '%s\n' "$salida" | sed 's/^/      /'
        [ "${leidos##* }" = "0" ] || \
          note "Marco: ${leidos##* } asset(s) omitidos (botones opacos o formatos raros); ejecuta nordify-xfwm4.py --dry-run para verlos."
      fi
    else
      warn "nordify-xfwm4.py falló al recolorear el marco"
      printf '%s\n' "$salida" | sed 's/^/      /'
      note "Marco: revisa el error de arriba; los assets originales siguen en $(pretty "$THEME_DIR")/xfwm4.orig."
    fi
  fi
fi

if [ -f "$THEME_DIR/xfwm4/themerc" ]; then
  set_key "$THEME_DIR/xfwm4/themerc" active_text_color "$FG"
  set_key "$THEME_DIR/xfwm4/themerc" inactive_text_color "$BG_MUTED"
  set_key "$THEME_DIR/xfwm4/themerc" title_shadow_active false
  set_key "$THEME_DIR/xfwm4/themerc" title_shadow_inactive false
  set_key "$THEME_DIR/xfwm4/themerc" title_alignment center
fi

# ── 3. Terminal ──────────────────────────────────────────────────────────────
step "Esquema de colores Nord para xfce4-terminal"

install_content "$TERM_SCHEME" <<'EOF'
[Scheme]
Name=Nord
ColorForeground=#D8DEE9
ColorBackground=#2E3440
ColorCursor=#D8DEE9
ColorSelection=#4C566A
ColorSelectionUseDefault=FALSE
ColorBoldUseDefault=TRUE
ColorPalette=#3B4252;#BF616A;#A3BE8C;#EBCB8B;#81A1C1;#B48EAD;#88C0D0;#E5E9F0;#4C566A;#BF616A;#A3BE8C;#EBCB8B;#81A1C1;#B48EAD;#8FBCBB;#ECEFF4
EOF
noop "actívalo en Terminal -> Preferencias -> Colores -> Preajustes: Nord"

# ── 4. xfconf: tema, panel, fondo, fuente ───────────────────────────────────
if [ "$HAVE_XFCONF" -eq 0 ]; then
  step "Ajustes de xfconf (omitido)"
  warn "sin xfconf-query no aplico tema/panel/fondo; hazlo desde la interfaz"
else
  step "Aplicando ajustes con xfconf-query"

  xfset xsettings /Net/ThemeName string "$THEME"
  if [ -f "$THEME_DIR/xfwm4/themerc" ]; then
    xfset xfwm4 /general/theme string "$THEME"
  fi

  # Panel: color sólido #2e3440 al 95%
  panels="$(xf_units xfce4-panel '/panels/panel-[0-9][0-9]*')"
  if [ -z "$panels" ]; then
    warn "no encuentro paneles en el canal xfce4-panel"
    note "Panel: ponlo a mano en Preferencias del panel -> Apariencia -> color sólido #2e3440."
  else
    for p in $panels; do
      xfset xfce4-panel "$p/background-style" uint 1
      xfset xfce4-panel "$p/background-rgba" double 0.180392 0.203922 0.250980 0.95
    done
  fi

  # Escritorio: color sólido (sin imagen)
  desks="$(xf_units xfce4-desktop '/backdrop/screen[0-9][0-9]*/[^/]*/workspace[0-9][0-9]*')"
  if [ -z "$desks" ]; then
    warn "no encuentro monitores en el canal xfce4-desktop"
    note "Fondo: Ajustes de escritorio -> Fondo -> color sólido #2e3440."
  else
    for d in $desks; do
      xfset xfce4-desktop "$d/image-style" int 0
      xfset xfce4-desktop "$d/color-style" int 0
      xfset xfce4-desktop "$d/rgba1" double 0.180392 0.203922 0.250980 1.0
    done
  fi

  # Fuente
  if command -v fc-list >/dev/null 2>&1 \
     && fc-list : family 2>/dev/null | tr ',' '\n' | sed 's/^[[:space:]]*//' | grep -qx 'Noto Sans'; then
    xfset xsettings /Gtk/FontName string "Noto Sans 10"
  else
    warn "Noto Sans no está instalada; dejo la fuente actual"
    note "Fuente: Noto Sans (paquete fonts-noto-core) no está; elige en Apariencia -> Fuentes (DejaVu Sans 10 o Cantarell 10 funcionan)."
  fi
fi

# ── 5. Iconos: decisión pendiente ───────────────────────────────────────────
step "Iconos"

CUR_ICONS=""
[ "$HAVE_XFCONF" -eq 1 ] && CUR_ICONS="$(xf_get xsettings /Net/IconThemeName)"
[ -n "$CUR_ICONS" ] && ok "iconos actuales: $CUR_ICONS"
warn "no cambio los iconos por ti: no existe un tema de iconos Nord nativo"
note "Iconos: instalados -> $(list_names '*/index.theme' "${ICON_DIRS[@]}" | grep -v '^hicolor$' | tr '\n' ' '). Para el look Nordic real necesitas Papirus-Nord o Zafiro (descarga); mientras, Adwaita o elementary-xfce-dark son lo más neutro."

# ── 6. Recarga y resumen ────────────────────────────────────────────────────
if [ "$CHANGED" -gt 0 ] && [ "$HAVE_XFCONF" -eq 1 ]; then
  command -v xfce4-panel >/dev/null 2>&1 && { xfce4-panel -r >/dev/null 2>&1 || true; }
  command -v xfdesktop  >/dev/null 2>&1 && { xfdesktop --reload >/dev/null 2>&1 || true; }
fi

step "Resumen"
printf '  cambios aplicados: %s\n' "$CHANGED"

if [ -n "$BACKUP_ROOT" ]; then
  printf '  copia de seguridad: %s\n' "$(pretty "$BACKUP_ROOT")"
  printf '  (cada original está ahí con su ruta completa; MANIFEST.txt lista origen -> copia)\n'
  printf '  revertir: cp -a "<copia del MANIFEST>" "<original del MANIFEST>"\n'
else
  printf '  copia de seguridad: ninguna (no se modificó ningún archivo existente)\n'
fi

if [ -n "$PENDING" ]; then
  printf '\n  Pendiente de decidir:\n%s' "$PENDING"
fi

cat <<'EOF'

  Siguiente: cierra sesión y vuelve a entrar (o reinicia el panel) para que
  todos los programas tomen el tema. Vuelve a ejecutar este script cuando
  quieras: solo aplicará lo que falte.
EOF
