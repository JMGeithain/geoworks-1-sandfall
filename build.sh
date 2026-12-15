#!/bin/sh
# Sandfall fuer das Ensemble-1.2-Profil bauen.
# Aufruf: SDK=/pfad/zu/pcgeos-1-sdk-v2 sh build.sh [test]
#   -> out/SANDFALL.GEO (deutsch) und out/en/SANDFAEN.GEO (englisch)
# "test" laesst danach die Emulator-Tests laufen (python3 mit unicorn und
# pillow): tests/run_tests.py, Bilder in tests/out/.
set -eu
cd "$(dirname "$0")"
HERE=$(pwd)
SDK=${SDK:-"$HERE/../pcgeos-1-sdk-v2"}
if [ ! -f "$SDK/sdk.pl" ]; then
    echo "SDK nicht gefunden: $SDK" >&2
    echo "SDK auf das pcgeos-1-sdk-v2-Verzeichnis setzen." >&2
    exit 2
fi
W=620
H=470
mkdir -p "$HERE/out"
python3 "$HERE/tools/build_icon.py" "$HERE/icon/icon_sandfall.pcx" "$HERE/out/icon" >/dev/null
# ---- deutsch: Sandfall ---------------------------------------------------
: > "$HERE/app/lang.inc"
(cd "$SDK" && perl sdk.pl check --project "$HERE/app" && perl sdk.pl build --project "$HERE/app" >/dev/null)
# Hilfetext und Formatlaeufe fuer das echte Hilfefenster (Chunks 0x8a/0x8e).
GA_LANG=de python3 "$HERE/tools/gen_helptext.py" 8a 8e "$HERE/out"
SDK="$SDK" perl "$HERE/tools/postbuild.pl" \
    "$SDK/build/sandfall/sandfall.geo" "$HERE/out/SANDFALL.GEO" "$HERE/out/icon" $W $H de
echo "Gebaut: $HERE/out/SANDFALL.GEO"

# ---- englisch: Sandfall EN -----------------------------------------------
EN="$HERE/out/app_en"
rm -rf "$EN"
mkdir -p "$EN" "$HERE/out/en"
cp "$HERE"/app/*.nasm "$HERE"/app/*.inc "$EN"/
echo '%define LANG_EN 1' > "$EN/lang.inc"
sed -e 's/"name": "sandfall"/"name": "sandfaen"/' \
    -e 's/"long_name": "Sandfall"/"long_name": "Sandfall EN"/' \
    -e 's/"token": "SNDF"/"token": "SNDE"/' "$HERE/app/project.json" > "$EN/project.json"
(cd "$SDK" && perl sdk.pl check --project "$EN" && perl sdk.pl build --project "$EN" >/dev/null)
GA_LANG=en python3 "$HERE/tools/gen_helptext.py" 8a 8e "$HERE/out/en"
SDK="$SDK" perl "$HERE/tools/postbuild.pl" \
    "$SDK/build/sandfaen/sandfaen.geo" "$HERE/out/en/SANDFAEN.GEO" "$HERE/out/icon" $W $H en
echo "Gebaut: $HERE/out/en/SANDFAEN.GEO"

if [ "${1:-}" = "test" ]; then
    nasm -f bin -I "$SDK/tools/ensemble12/" -I "$HERE/app/" \
        -o "$HERE/tests/g.bin" "$HERE/tests/wrap.nasm"
    (cd "$HERE/tests" && python3 run_tests.py)
fi
