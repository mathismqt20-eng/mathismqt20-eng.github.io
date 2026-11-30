#!/bin/bash
# Installation de Tableau Perso sur un Mac.
# Usage (dans l'app Terminal) :
#   curl -fsSL https://mathismqt20-eng.github.io/install.sh | bash
#
# Ce script : installe Node.js dans ton dossier personnel (sans mot de passe), télécharge
# la dernière version signée de Tableau Perso, vérifie sa signature, l'installe dans
# ~/TableauPerso, crée l'icône « Tableau Perso » sur le Bureau et l'ouvre.
# Rien n'est installé en dehors de ton dossier personnel.
set -euo pipefail

MANIFEST_URL="https://mathismqt20-eng.github.io/version.json"
PUBLIC_KEY='-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAuJ0vKtRDtKdAFoE5kPHXgCXltLvVcGPT4zxH535xJPE=
-----END PUBLIC KEY-----'
APP="$HOME/TableauPerso"
NODE_DIR="$HOME/.local/node"

say() { printf '\n\033[1m%s\033[0m\n' "$1"; }
fail() { printf '\n\033[31m✗ %s\033[0m\n' "$1"; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "Ce programme d'installation est prévu pour Mac."
[ "$(id -u)" != "0" ] || fail "Ne lance pas l'installation avec sudo."

# Téléchargements : 3 essais, délai maximum, barre de progression pour les gros fichiers
get()  { curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 20 --max-time 120 "$1" -o "$2"; }
getp() { curl -fL -# --retry 3 --retry-delay 3 --connect-timeout 20 --max-time 900 "$1" -o "$2"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ---------- 1. Node.js ----------
node_ok() { "$1" -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)' 2>/dev/null; }
if [ -x "$NODE_DIR/bin/node" ] && node_ok "$NODE_DIR/bin/node"; then
  say "1/5 · Node.js est déjà installé ✓"
else
  say "1/5 · Installation de Node.js (moteur du dashboard)…"
  case "$(uname -m)" in arm64) ARCH=arm64 ;; x86_64) ARCH=x64 ;; *) fail "Processeur non reconnu." ;; esac
  # (téléchargé dans un fichier d'abord : couper le flux en cours de route ferait échouer le script)
  get https://nodejs.org/dist/index.json "$TMP/index.json" || fail "Impossible de joindre nodejs.org. Vérifie ta connexion Internet."
  V=$(grep -o '"version":"v[0-9.]*"[^}]*"lts":"[A-Za-z]*"' "$TMP/index.json" | sed -n '1s/.*"version":"\(v[0-9.]*\)".*/\1/p')
  [ -n "$V" ] || fail "Impossible de trouver la version de Node.js."
  F="node-$V-darwin-$ARCH.tar.gz"
  echo "   Téléchargement de Node.js $V (environ 50 Mo)…"
  getp "https://nodejs.org/dist/$V/$F" "$TMP/$F" || fail "Téléchargement de Node.js impossible. Vérifie ta connexion et relance."
  get "https://nodejs.org/dist/$V/SHASUMS256.txt" "$TMP/SHASUMS256.txt" || fail "Téléchargement de Node.js impossible."
  (cd "$TMP" && grep " $F\$" SHASUMS256.txt | shasum -a 256 -c - >/dev/null) || fail "Le téléchargement de Node.js est corrompu."
  mkdir -p "$HOME/.local"
  tar -xzf "$TMP/$F" -C "$TMP"
  rm -rf "$NODE_DIR"
  mv "$TMP/node-$V-darwin-$ARCH" "$NODE_DIR"
  echo "   Node.js $V installé ✓"
fi
export PATH="$NODE_DIR/bin:$PATH"

# ---------- 2. Téléchargement + vérification de la signature ----------
say "2/5 · Téléchargement de Tableau Perso…"
get "$MANIFEST_URL?t=$(date +%s)" "$TMP/version.json" || fail "Impossible de joindre le serveur de mises à jour."
ZIP_URL=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).url)' "$TMP/version.json")
getp "$ZIP_URL" "$TMP/paquet.zip" || fail "Téléchargement du paquet impossible. Vérifie ta connexion et relance."
PUBLIC_KEY="$PUBLIC_KEY" node -e '
  const fs=require("fs"),c=require("crypto");
  const m=JSON.parse(fs.readFileSync(process.argv[1],"utf8")), z=fs.readFileSync(process.argv[2]);
  if(c.createHash("sha256").update(z).digest("hex")!==m.sha256){console.error("empreinte incorrecte");process.exit(1)}
  const ok=c.verify(null,Buffer.from(`tableau-perso|${m.version}|${m.sha256}`),c.createPublicKey(process.env.PUBLIC_KEY),Buffer.from(m.signature,"base64"));
  if(!ok){console.error("signature invalide");process.exit(1)}
  console.log("   Version "+m.version+" — signature vérifiée ✓");
' "$TMP/version.json" "$TMP/paquet.zip" || fail "Le paquet n'est pas authentique : installation annulée."

# ---------- 3. Installation des fichiers ----------
say "3/5 · Installation dans ${APP}…"
/usr/bin/ditto -x -k "$TMP/paquet.zip" "$TMP/x"
mkdir -p "$APP"
/usr/bin/rsync -a --delete --exclude=/data/ --exclude=/secrets/ --exclude=/.env.local --exclude=/node_modules/ --exclude=/.next/ "$TMP/x/app/" "$APP/"
cd "$APP"
if [ ! -f .env.local ]; then
  echo "SESSION_SECRET=$(node -e 'process.stdout.write(require("crypto").randomBytes(32).toString("hex"))')" > .env.local
  chmod 600 .env.local
fi

# ---------- 4. Composants + préparation ----------
say "4/5 · Installation des composants et préparation (1 à 2 minutes)…"
# Jusqu'à 3 essais si la connexion coupe pendant le téléchargement
ok=""
for essai in 1 2 3; do
  if npm ci --no-audit --no-fund --loglevel=error --fetch-retries=5 --fetch-retry-mintimeout=5000; then ok=1; break; fi
  echo "   Connexion interrompue, nouvel essai ($essai/3)…"; sleep 5
done
[ -n "$ok" ] || fail "Impossible de télécharger les composants. Vérifie ta connexion Internet et relance l'installation."
npx next build >/dev/null || fail "La préparation a échoué. Relance l'installation."
echo "   Prêt ✓"

# ---------- 5. Appli « Tableau Perso » ----------
say "5/5 · Création de l'appli « Tableau Perso »…"
LABEL="be.tableauperso.serveur"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BUNDLE="$HOME/Applications/Tableau Perso.app"

# Moteur en arrière-plan (démarre à l'ouverture de session, redémarre s'il s'arrête)
mkdir -p "$HOME/Library/LaunchAgents" "$APP/data"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/bin/zsh</string><string>$APP/distribution/serve.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$APP/data/serveur.log</string>
  <key>StandardErrorPath</key><string>$APP/data/serveur.log</string>
</dict></plist>
PL
if [ -z "${TABLEAU_NO_AGENT:-}" ]; then
  launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
fi

# L'appli elle-même (dans ~/Applications, visible dans le Launchpad et Spotlight)
# Mini-appli AppleScript (format qu'Apple sait lancer, sans compte développeur payant) :
# elle exécute distribution/app-main.sh (mises à jour, démarrage du moteur, ouverture de la fenêtre).
rm -rf "$BUNDLE"
mkdir -p "$HOME/Applications"
osacompile -o "$BUNDLE" -e 'do shell script "/bin/zsh \"$HOME/TableauPerso/distribution/app-main.sh\" > /dev/null 2>&1 &"' || fail "Impossible de créer l'appli."
cp distribution/AppIcon.icns "$BUNDLE/Contents/Resources/applet.icns"
rm -f "$BUNDLE/Contents/Resources/Assets.car"
/usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile applet" "$BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string applet" "$BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string be.tableauperso.app" "$BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier be.tableauperso.app" "$BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName Tableau Perso" "$BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
codesign --force --deep -s - "$BUNDLE" >/dev/null 2>&1 || true
touch "$BUNDLE"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$BUNDLE" >/dev/null 2>&1 || true

# Ajout au Dock (si pas déjà présent)
if [ -z "${TABLEAU_NO_DOCK:-}" ] && ! defaults read com.apple.dock persistent-apps 2>/dev/null | grep -qE "Tableau( |%20)Perso.app"; then
  defaults write com.apple.dock persistent-apps -array-add "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file://$BUNDLE/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"
  killall Dock >/dev/null 2>&1 || true
fi
rm -f "$HOME/Desktop/Tableau Perso.command"

say "🎉 Installation terminée !"
echo "Tableau Perso est dans ton Dock et dans le dossier Applications. Il s'ouvre…"
[ -n "${TABLEAU_NO_OPEN:-}" ] || open "$BUNDLE"
