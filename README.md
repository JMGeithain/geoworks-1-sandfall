# Sandfall für GeoWorks 1 – Version 1.0

*English edition: **Sandfall EN** (`SANDFAEN.GEO`), see [readme.txt](readme.txt).*

Sand-Block-Spiel als native 8086-Anwendung für das Ensemble-1.2-Profil des
[PC/GEOS 1 SDK](https://github.com/dnesbitt142/pcgeos-1-sdk-v2)
(GeoWorks 1.28). Vorbild sind die Sand-Block-Spiele fürs iPhone; es ist eine
eigene Umsetzung, Code und Grafik wurden nicht übernommen.

![Spiel mit 64K-Farben (Emulator-Test)](docs/spiel.png)

In GeoWorks 1.28 mit dem VGA-Treiber (16 Farben):

![GeoWorks 1.28, VGA](docs/geoworks128_vga.png)

## Spielregeln

- Rechts liegen drei Formen aus Sand, jede in einer Farbe. Man lässt sie
  nacheinander auf das Spielfeld fallen.
- Jedes Sandkorn fällt gerade nach unten; ist darunter besetzt, rutscht es
  schräg nach unten links oder rechts, wenn dort frei ist. So entstehen
  Sandberge.
- Reicht eine Farbe ohne Unterbrechung von der linken bis zur rechten Wand,
  verschwindet der ganze zusammenhängende Sand dieser Farbe. Die Körner
  müssen sich berühren, auch schräg über Eck. Der Sand darüber rutscht nach
  und kann eine Kette auslösen.
- Bleibt nach einem Wurf Sand über der roten Linie liegen, ist das Spiel
  vorbei.

Punkte: 6 je Block einer Form, 1 je verschwundenem Korn mal der Runde der
Kette. Ab 10 000 Punkten (Stufe 2) kommt Orange als fünfte Farbe hinzu, ab
30 000 Lila als sechste. Der Rekord steht in `GEOWORKS\STATE\SANDFALL.SCO`.

## Bedienung

| Eingabe | Wirkung |
|---|---|
| Klick auf eine Form rechts / **1 2 3** | Form wählen (erscheint über dem Feld) |
| Ziehen mit gedrückter Maustaste, loslassen | Form folgt der Maus und fällt beim Loslassen |
| Klick ins Feld, ziehen, loslassen | dasselbe mit der gewählten Form |
| Loslassen über der Ablage rechts | abbrechen, die Form bleibt gewählt |
| Pfeil links / rechts | Form verschieben |
| Leertaste, Eingabe, Pfeil runter | fallen lassen |
| Pfeil hoch | nächste Form |
| **N** | neues Spiel |

Menüs: **Spiel** (Neues Spiel, Info über Sandfall, Verlassen F3) und
**Hilfe ▸ Hilfe zu Sandfall** (echtes Hilfefenster, Esc schließt).

## Bildschirmfüllend

Das Fenster lässt sich vergrößern und maximieren; Korngröße, Spielfeld und
Ablage richten sich nach der Fenstergröße. Mit einem Bildschirmtreiber für
64K oder mehr Farben (z. B. BB72_64.GEO, BB96_64.GEO, BB120_64.GEO,
VESA64K.GEO) erkennt Sandfall das über `GEOS.INI` und zeichnet die Körner
mit feinen Schattierungen, sonst mit den 16 GEOS-Farben.

## Installation

GeoWorks beenden, `SANDFALL.GEO` (bzw. `SANDFAEN.GEO`) nach
`GEOWORKS\WORLD` kopieren, GeoWorks starten.

## Bauen und testen

```sh
SDK=/pfad/zu/pcgeos-1-sdk-v2 sh build.sh        # out/SANDFALL.GEO, out/en/SANDFAEN.GEO
SDK=/pfad/zu/pcgeos-1-sdk-v2 sh build.sh test   # dazu die Emulator-Tests
```

Die Tests (`tests/run_tests.py`, Python 3 mit `unicorn` und `pillow`) lassen
den 8086-Code in einem Emulator laufen: Speicher, Echtfarb-Erkennung und
Aufteilung bei verschiedenen Fenstergrößen, Ziehen mit der Maus, die
Sandregel, das Abräumen gegen eine Python-Referenz, ein ganzes Spiel per
Tastatur bis zum Ende und die Rekorddatei. Bilder landen in `tests/out/`.

Aufbau: `app/sandfall.nasm` (Spiel), `tools/postbuild.pl` (Menüs,
Hilfefenster, Info-Dialog, wachsende Ansicht, Icon; nach Sarkwo 1.2 und
GeoMaler 1.0), `tools/make_icon.py` (Icon), `tools/help_de.txt` /
`tools/help_en.txt` (Hilfe).

## Lizenz

Copyright 2026 Johannes Möller, Syhra – Apache License 2.0 (siehe
[LICENSE](LICENSE)).
