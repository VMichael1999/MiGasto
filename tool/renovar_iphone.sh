#!/bin/zsh
# Renueva la firma de MiGasto en el iPhone.
#
# Con una cuenta gratuita de Apple, la app (y cada extensión) se firma con un permiso que vence a
# los 7 días; después iOS dice que la app «ya no está disponible». Este script:
#   1. mira cuándo vence el permiso de la última compilación y, si faltan más de
#      MIGASTO_DIAS_ANTES días (2 por defecto), no hace nada;
#   2. aparta los permisos guardados en la Mac para que Xcode pida unos nuevos de 7 días
#      (si la compilación falla, los devuelve);
#   3. compila en release desde main e instala encima de la app, por cable o Wi-Fi: los datos se
#      mantienen.
#
# Uso:
#   tool/renovar_iphone.sh             renueva si hace falta
#   tool/renovar_iphone.sh --forzar    renueva aunque falten días
#   tool/renovar_iphone.sh --instalar  deja una tarea diaria (20:00) en launchd
#   tool/renovar_iphone.sh --quitar    quita la tarea
#
# Datos personales por variables de entorno (la tarea de launchd los guarda fuera del proyecto):
#   MIGASTO_IPHONE  identificador del iPhone (xcrun devicectl list devices)
#   MIGASTO_TEAM    equipo de firma de Apple (DEVELOPMENT_TEAM)

set -u
setopt null_glob

# Dentro de una función, $0 es el nombre de la función: la ruta del script se toma aquí.
SCRIPT="${0:A}"
REPO="${SCRIPT:h:h}"
FLUTTER="${MIGASTO_FLUTTER:-$HOME/fvm/versions/3.47.5/bin/flutter}"
DIAS_ANTES="${MIGASTO_DIAS_ANTES:-2}"
ESTADO="$HOME/Library/Application Support/MiGasto/renovacion"
REGISTRO="$ESTADO/renovacion.log"
COMPILACION="$ESTADO/ultima-compilacion.log"
PERFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
APARTADOS="$ESTADO/perfiles-anteriores"
APP="$REPO/build/ios-device/Build/Products/Release-iphoneos/Runner.app"
ETIQUETA="com.migasto.renovar-iphone"
TAREA="$HOME/Library/LaunchAgents/$ETIQUETA.plist"
APLICACION="$ESTADO/MiGasto Renovar.app"

# launchd arranca con un PATH mínimo: CocoaPods, Homebrew y las herramientas del sistema.
export PATH="$HOME/.gem/ruby/2.6.0/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export LANG="en_US.UTF-8"

mkdir -p "$ESTADO"

anotar() { print -r -- "$(date '+%Y-%m-%d %H:%M:%S')  $*" >> "$REGISTRO"; print -r -- "$*"; }

avisar() {
  # Aviso en la Mac (Centro de notificaciones).
  osascript -e "display notification \"${1//\"/\\\"}\" with title \"MiGasto\"" >/dev/null 2>&1 || true
}

fallar() { anotar "ERROR: $1"; avisar "$1"; exit 1; }

# Fecha (segundos) en que vence el primer permiso de la app y sus extensiones; 0 si no hay app.
vencimiento() {
  local menor=0 perfil fecha segundos
  for perfil in "$APP/embedded.mobileprovision" "$APP"/PlugIns/*.appex/embedded.mobileprovision; do
    [[ -f "$perfil" ]] || continue
    fecha=$(security cms -D -i "$perfil" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null) || continue
    segundos=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$fecha" +%s 2>/dev/null) || continue
    if (( menor == 0 || segundos < menor )); then menor=$segundos; fi
  done
  print -r -- $menor
}

fecha_legible() { date -r "$1" '+%d/%m/%Y %H:%M'; }

# macOS no deja que una tarea de launchd lea ~/Documents (privacidad). Por eso la tarea abre una
# mini app («MiGasto Renovar») que corre este script: la primera vez macOS pregunta si puede
# acceder a Documentos, y el permiso queda solo para esa app.
instalar_tarea() {
  [[ -n "${MIGASTO_IPHONE:-}" && -n "${MIGASTO_TEAM:-}" ]] ||
    { print "Faltan MIGASTO_IPHONE y MIGASTO_TEAM."; exit 1; }
  rm -rf "$APLICACION"
  osacompile -o "$APLICACION" -e "do shell script \"MIGASTO_IPHONE=$MIGASTO_IPHONE MIGASTO_TEAM=$MIGASTO_TEAM /bin/zsh '$SCRIPT' >> '$ESTADO/launchd.log' 2>&1 || true\"" ||
    { print "No pude crear $APLICACION."; exit 1; }
  # Sin ícono en el Dock: corre en segundo plano.
  plutil -insert LSUIElement -bool true "$APLICACION/Contents/Info.plist"
  codesign --force --sign - "$APLICACION" 2>/dev/null
  mkdir -p "${TAREA:h}"
  cat > "$TAREA" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$ETIQUETA</string>
  <key>ProgramArguments</key>
  <array><string>$APLICACION/Contents/MacOS/applet</string></array>
  <!-- Todos los días a las 20:00; si la Mac estaba dormida, corre al despertar. -->
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>20</integer><key>Minute</key><integer>0</integer></dict>
</dict>
</plist>
PLIST
  launchctl bootout "gui/$(id -u)/$ETIQUETA" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$TAREA" && print "Tarea instalada: $TAREA (todos los días a las 20:00)."
}

quitar_tarea() {
  launchctl bootout "gui/$(id -u)/$ETIQUETA" 2>/dev/null || true
  rm -f "$TAREA"
  rm -rf "$APLICACION"
  print "Tarea quitada."
}

case "${1:-}" in
  --instalar) instalar_tarea; exit 0 ;;
  --quitar) quitar_tarea; exit 0 ;;
  --forzar|"") ;;
  *) print "Uso: $0 [--forzar | --instalar | --quitar]"; exit 2 ;;
esac

[[ -n "${MIGASTO_IPHONE:-}" && -n "${MIGASTO_TEAM:-}" ]] || fallar "Faltan MIGASTO_IPHONE y MIGASTO_TEAM."

# 1. ¿Hace falta?
vence=$(vencimiento)
if [[ "${1:-}" != "--forzar" ]] && (( vence > 0 )) && (( vence - $(date +%s) > DIAS_ANTES * 86400 )); then
  anotar "Vigente hasta $(fecha_legible $vence): no hace falta renovar."
  exit 0
fi

# 2. ¿Está el iPhone a la vista (cable o la misma red Wi-Fi)?
if ! xcrun devicectl list devices 2>/dev/null | grep -F "$MIGASTO_IPHONE" | grep -Eq "available|connected"; then
  fallar "No encontré el iPhone (¿misma red Wi-Fi?). Reintento mañana a las 20:00."
fi

# 3. Solo desde main y sin cambios a medias (la firma personal de Xcode no cuenta).
cd "$REPO" || fallar "No encontré el proyecto en $REPO."
rama=$(git branch --show-current)
cambios=$(git status --porcelain --untracked-files=no | grep -v " ios/Runner.xcodeproj/project.pbxproj$")
if [[ "$rama" != "main" || -n "$cambios" ]]; then
  fallar "Renovación pendiente: el proyecto está en la rama «$rama» o con cambios sin guardar."
fi

# 4. Apartar los permisos de MiGasto para que Xcode pida unos nuevos de 7 días.
rm -rf "$APARTADOS"; mkdir -p "$APARTADOS"
for perfil in "$PERFILES"/*.mobileprovision; do
  id=$(security cms -D -i "$perfil" 2>/dev/null | plutil -extract Entitlements.application-identifier raw -o - - 2>/dev/null)
  [[ "$id" == "$MIGASTO_TEAM.com.migasto.co" || "$id" == "$MIGASTO_TEAM.com.migasto.co."* ]] && mv "$perfil" "$APARTADOS/"
done
devolver_perfiles() { mv "$APARTADOS"/*.mobileprovision "$PERFILES/" 2>/dev/null; }

# 5. Compilar e instalar.
anotar "Renovando (vencía $( (( vence > 0 )) && fecha_legible $vence || print 'sin compilación previa'))…"
if ! "$FLUTTER" build ios --release --config-only --no-pub > "$COMPILACION" 2>&1; then
  devolver_perfiles; fallar "Falló la preparación de Flutter; mira $COMPILACION."
fi
if ! xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
    -destination "id=$MIGASTO_IPHONE" -derivedDataPath build/ios-device \
    DEVELOPMENT_TEAM="$MIGASTO_TEAM" CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates build \
    >> "$COMPILACION" 2>&1; then
  devolver_perfiles; fallar "Falló la compilación; mira $COMPILACION."
fi
if ! xcrun devicectl device install app --device "$MIGASTO_IPHONE" "$APP" >> "$COMPILACION" 2>&1; then
  fallar "Compilé, pero no pude instalar en el iPhone; reintento mañana."
fi

nuevo=$(vencimiento)
anotar "Listo: MiGasto renovado hasta $(fecha_legible $nuevo) ($(git log --oneline -1))."
avisar "MiGasto renovado en tu iPhone hasta el $(fecha_legible $nuevo)."
