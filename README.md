# da3Dalus Testflug

Echtzeitsimulation für RC-Modelle und UAVs. Ein Flugzeug aus da3Dalus wird eingelesen und kann danach auf einem Modellflugplatz geflogen werden, per Tastatur oder mit einem echten Sender unter EdgeTX. Engine ist Godot 4.8, der Flugkern ist ein eigenes C++-Programm mit 1 ms Rechenschritt.

![Start vor den Bergen](docs/images/start.jpg)
![Dorf](docs/images/dorf.jpg)

## Starten

Voraussetzung: Mac mit M-Chip, Xcode Command Line Tools, [Homebrew](https://brew.sh).

```bash
brew install cmake uv && brew install --cask godot
```

Danach `Testflug starten.command` doppelklicken. Beim ersten Mal wird der Flugkern gebaut, das dauert etwa zwei Minuten und braucht Internet (godot-cpp und nlohmann/json).

## Fliegen

| Taste | Wirkung |
|---|---|
| Pfeile | Querruder und Höhenruder (Pfeil runter = ziehen), mit Umschalt volle Ausschläge |
| A / D | Seitenruder |
| W / S | Gas |
| F | Klappen |
| C / Z | Kamera wechseln / Zoom der Pilotensicht |
| R / P / Esc | neu starten / Pause / Menü |

Im Menü sind Flugzeug, Startart und Wetter einstellbar: Wind, Windrichtung, Böigkeit, Thermik, Wolkenbasis, Bewölkung, Temperatur. Die Quellwolken stehen über den Aufwinden, die der Flugkern rechnet. Südwind trägt am Hang nördlich des Platzes.

Nach einer Landung oder einem Absturz zeigt Esc den Flugbericht. Bericht (`.md`) und Messwerte (`.csv`, 20 je Sekunde) liegen im Ordner, den die Schaltfläche öffnet.

## Sender mit EdgeTX

1. Am Sender ein Modell ohne Mischer verwenden: ein Kanal je Funktion. Delta- und V-Leitwerk-Mischer rechnet die Simulation selbst.
2. Sender einschalten, per USB-Datenkabel anschließen, am Sender „USB Joystick“ wählen.
3. Im Menü „Sender einrichten“ und den Anweisungen folgen. Reihenfolge und Richtung der Kanäle werden dabei erkannt, das Profil bleibt gespeichert.

Funktionen müssen auf den Kanälen 1 bis 8 liegen. Die Kanäle ab 9 sendet EdgeTX als Tasten. Expo und Dual Rate aus dem Sender wirken unverändert.

## Flugzeuge einlesen

Aus dem laufenden da3Dalus oder aus einer Datei im Format AIRPLANE-GEOMETRY:

```bash
uv run python -m importer list
```

```bash
uv run python -m importer da3dalus JAGUAR
```

```bash
uv run python -m importer file pfad/zu/modell.airplane.json --strength structure_strength.json
```

Das Ergebnis liegt in `game/aircraft/<name>/` und steht beim nächsten Start im Menü. Was im Dokument fehlt (meist Motor, Akku, Propeller und Fahrwerk), schätzt der Importer. Jede Schätzung steht im Menü und im Flugbericht.

`--strength` übernimmt Grenz- und Bruchmoment der Flügelwurzel. Damit zeigt die Simulation die Auslastung an und der Flügel bricht bei Überlast. Erwarteter Aufbau:

```json
{"structure_strength": [{"attached_to": "main_wing", "source": "…",
  "stations": [{"y_m": 0.0, "limit_moment_nm": 4.0, "ultimate_moment_nm": 6.0}]}]}
```

## Prüfen

```bash
build/flight_core_tests && uv run pytest
```

```bash
./Testflug\ starten.command --windowed -- circuit /tmp
```

Statt `circuit` (Platzrunde und Absturz) gehen auch `transmitter` (nachgeahmter Sender), `thermal` (Segler im Aufwind), `weather` und `tour`. Jeder Lauf fliegt selbstständig, prüft das Ergebnis und legt Bilder im angegebenen Ordner ab.

Rechenmodell, Quellen, Vergleich mit da3Dalus und bekannte Grenzen: [docs/flugphysik.md](docs/flugphysik.md).

## Herkunft der Modelldaten

Die sechs mitgelieferten Flugzeuge sind aus den Referenzdokumenten in [da3Dalus](https://github.com/szymansk/da3Dalus) (`aero_kernel/reference`, Apache License 2.0) abgeleitet. Gelände, Bäume, Häuser, Himmel und Klänge entstehen beim Start im Programm.
