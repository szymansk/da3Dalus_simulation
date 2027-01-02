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
| J / L / I / K, H | FPV-Kamera drehen, wieder geradeaus |
| T | mit Head-Tracking am Platz: frei umsehen oder automatisch dem Flugzeug folgen |
| 1 bis 6 | mit INAV: Manuell, Acro, Angle, Höhe halten, Position halten, Rückkehr |
| 7 | mit INAV: Autotrim ein und aus |
| O | mit INAV: INAV-Display ein und aus, getrennt für FPV-Bild und Außenansichten |
| M, + / − | Übersichtskarte ein und aus, Maßstab ändern (auch mit dem Mausrad) |
| B | Schiebefaden im FPV-Bild ein und aus |
| N | Markierungen in der Landschaft ein und aus |
| V | Vario-Ton ein und aus |
| R / P / Esc | neu starten / Pause / Menü |

Oben links steht, was gerade aktiv ist: INAV-Modus, Kamera, Steuerung, Klappen und Wetter. Blau heißt aktiv. Orange heißt: gewählt, aber von INAV noch nicht bestätigt.

![Aktive Einstellungen oben links](docs/images/einstellungen.jpg)

Der **Vario-Ton** klingt wie bei den Bräuniger-Geräten der Gleitschirmflieger: Ab 0,1 m/s Steigen piept er, je besser das Steigen, desto höher und schneller. Ab 1 m/s Sinken brummt ein tiefer Dauerton, der mit dem Sinken tiefer wird. Dazwischen ist es still. Er zeigt das reine Steigen des Modells, also auch hochgezogene Fahrt. Grundlage ist die Anleitung des IQ-BASIC-GPS von 2010; wie stark sich Tonhöhe und Tonfolge je m/s ändern, steht dort nicht in Zahlen und ist nach Gehör gewählt. In der F3F- und F5J-Wertung bleibt er stumm, weil die Regeln Variometer verbieten.

Oben rechts zeigt die Übersichtskarte (Norden oben) das Flugzeug als roten Pfeil mit seiner Spur, den Piloten als blauen Punkt und die wichtigsten Orte. Liegt der Pilot außerhalb des Ausschnitts, zeigt ein blauer Pfeil am Rand zu ihm. Ganz herausgezoomt zeigt sie das ganze Gebiet.

![Übersichtskarte](docs/images/karte.jpg)

### Eigener Startpunkt und Markierungen

Im Menü öffnet „Karte und Markierungen“ eine große Karte des gewählten Orts. Mit „Startpunkt wählen“ setzt ein Klick den Start; stehen dort Bäume oder Häuser, rückt er auf den nächsten freien Fleck im Umkreis von 80 m. Mit „Markierung setzen“ entsteht bei jedem Klick eine Markierung, die sich umbenennen und löschen lässt. Ziehen verschiebt die Karte, das Mausrad zoomt. Im Flug stehen die Markierungen mit Name und Entfernung in der Landschaft und auf der Übersichtskarte. Startpunkt und Markierungen bleiben für jeden Ort gespeichert.

![Startpunkt und Markierungen](docs/images/markierungen.jpg)

![INAV-Display im FPV-Bild](docs/images/inav_display.jpg)

Neben der Flugzeugauswahl dreht sich eine Voransicht des Flugzeugs, abwechselnd von oben und von unten gesehen. Bei offener Liste zeigt sie den Eintrag unter der Maus. Jedes Flugzeug hat kräftige Farben auf der Oberseite und schwarz-weiße Balken auf der Unterseite, damit die Fluglage auch aus der Entfernung erkennbar ist. Die Farben sind frei gewählt und nicht die der Vorbilder.

![Voransicht in der Flugzeugauswahl](docs/images/auswahl.jpg)

Im Menü sind Flugzeug, Ort, Startart und Wetter einstellbar: Wind, Windrichtung, Böigkeit, Thermik, Wolkenbasis, Bewölkung, Temperatur. Die Quellwolken stehen über den Aufwinden, die der Flugkern rechnet. Südwind trägt am Hang nördlich des Platzes.

Nach einer Landung oder einem Absturz zeigt Esc den Flugbericht. Bericht (`.md`) und Messwerte (`.csv`, 20 je Sekunde) liegen im Ordner, den die Schaltfläche öffnet.

## Orte

- **Modellflugplatz:** Graspiste, Dorf, Wald, Hang im Norden, Berge.
- **Düne am Meer:** Du stehst auf einer 17 m hohen Düne und schaust aufs Meer. Der Seewind steigt vor der Düne auf. Der Aufwind ergibt sich aus Windstärke, Windrichtung und Dünenform: am stärksten vor der oberen Hälfte des Hangs, hinter dem Kamm geht es abwärts. Start aus der Hand. Gut zum Soaren ist der Segler DARDO bei 5 bis 8 m/s aus 230 bis 310°. Dreht der Wind auf Land, trägt die Düne nicht mehr.

![Düne am Meer](docs/images/duene.jpg)

- **Hangkante im Mittelgebirge:** Ein 70 m hoher Rücken quer zum Südwind, vorn starker Aufwind, hinten ein steiler Abfall mit Abwind und Rückströmung. Hier wird die Übung „Raus aus dem Lee“ geflogen. Bei 8 m/s Wind bläst es an der Kante mit rund 12 m/s, leichte Modelle brauchen also Ballast oder weniger Wind.

- **Karlsruhe bis Pfinztal:** 23 × 10 km echte Landschaft vom Rheinhafen über die Stadt und Durlach bis Söllingen, mit Geländehöhen, Gebäuden samt Dachformen, Luftbildern und Bäumen an ihrem echten Platz. Vier Startplätze: Rheinhafen, Schlossgarten, Durlach am Turmberg, Pfinztal-Söllingen. Start aus der Hand. Am besten kommt die Gegend mit der FPV-Kamera oder dem Verfolger (Taste C) zur Geltung.

![Karlsruhe](docs/images/karlsruhe.jpg)

Beim ersten Start lädt die Simulation das Gebiet einmalig herunter (358 MB) und legt es im Benutzerordner ab. Das Menü zeigt den Fortschritt, geflogen werden kann währenddessen an den anderen Orten. Fassadenfarben, Fenster und Baumarten sind erfunden, weil die Daten sie nicht enthalten. Westlich der Landesgrenze am Rhein fehlen Daten, dort ist die Landschaft aufgefüllt.

## F3F-Wettbewerb an der Düne

F3F ist Hangflug auf Zeit: zehn Strecken zu je 100 m zwischen zwei Wendemarken, immer an der Hangkante entlang. Wähle als Ort die Düne und darunter „F3F-Training gegen die Uhr“ oder „F3F-Wettbewerb, 4 Durchgänge, 3 Gegner“.

![F3F an der Düne](docs/images/f3f.jpg)

1. Du hast 30 s bis zum Wurf. Die Leertaste wirft das Modell, am Sender der Gasknüppel nach vorn. Der Motor bleibt immer aus, INAV auch.
2. Fliege innerhalb von 30 s über Basis A (rote Flaggen) hinaus und kehre um. Mit dem Überflug Richtung Basis B (blaue Flaggen) läuft die Zeit, sonst nach Ablauf der 30 s.
3. An jeder Wendemarke ertönt ein Signal, sobald ein Teil des Modells die Marke passiert hat. Vor der letzten Strecke sind es zwei Töne.
4. Nach der zehnten Strecke muss das ganze Modell innerhalb von 5 s über deine Standhöhe steigen und danach im Umkreis von 200 m an Land landen. Eine Bruchlandung an Land zählt noch, denn der Regeltext straft nur Teile, die in der Luft verloren gehen.

Die orange Leine hinter der Kante ist die Sicherheitslinie. Jeder Überflug während des Zeitflugs kostet 100 Punkte. Der Schnellste eines Durchgangs bekommt 1000 Punkte, die anderen anteilig. Nach vier Durchgängen wird der schlechteste gestrichen. Liegt der Wind 20 s lang außerhalb von 3 bis 25 m/s oder mehr als 45° schräg, wird der Flug wiederholt.

**Ballast** macht das Modell schwerer und damit schneller, erlaubt sind bis unter 75 g/dm² und 5 kg. Das Menü schlägt passend zum Wind etwas vor. **Die Gegner** fliegen dasselbe Flugzeug mit eigenem Ballast durch dieselbe Flugphysik. Sie sind keine vorgegebenen Zeiten und machen auch Fehler. Im Wettbewerb sind Fahrt- und Höhenanzeige ausgeblendet und du fliegst vom Hang aus, weil die Regeln Flugdaten verbieten. Im Training bleibt beides frei. Tasten: Eingabe oder R nächster Flug, G Flug aufgeben. Die Bestzeit je Flugzeug wird gespeichert.

Die Zahlen stammen aus dem FAI Sporting Code, Section 4, Volume F3 Soaring, Ausgabe 2025 Version 2, und stehen mit Paragrafen in `game/competitions/f3f.json`. Vereinfacht sind: keine Vorbereitungszeit und keine Gruppen, keine Strafe für Berührungen hinter der Sicherheitslinie, Elektrosegler sind mit stehendem Motor zugelassen, und die Größe des Landefelds ist frei gewählt, weil die Regeln sie dem Veranstalter überlassen.

## Übung: Raus aus dem Lee

![Raus aus dem Lee](docs/images/lee.jpg)

Für Hangsegler mit einem Motor, der nur kurz läuft. Der Wind hat das Modell hinter die Kante getragen, dort sinkt die Luft. Wähle die Hangkante im Mittelgebirge oder die Düne und darunter „Raus aus dem Lee“.

1. Das Modell steht 40 m hinter und 5 m über der Kante. Die Leertaste lässt es los.
2. Der Motor darf einmal laufen, höchstens 10 s. Leertaste oder Gasknüppel schaltet ihn ein und wieder aus.
3. Geschafft ist es, wenn das Modell 3 s lang ohne Motor mindestens 10 m vor und 5 m über der Kante gleitet. Danach beginnt der nächste Flug 20 m weiter hinten, bis 160 m.

Die Anzeige nennt Motorlaufzeit und verbrauchte Energie, die größte geschaffte Entfernung je Flugzeug wird gespeichert. Laufzeit, Abstände und Höhen sind frei gewählt, das ist keine Wettbewerbsklasse. Wie weit hinten ein Motorlauf noch reicht, rechnet der Computerpilot aus: `lee_pilots` (siehe unten), mit `DA3DALUS_AIRCRAFT=<Ordner>` auch für ein Flugzeug außerhalb der Simulation.

## F5J-Wettbewerb am Modellflugplatz

F5J ist Thermikflug mit Elektrostart: kurz mit Motor steigen, zehn Minuten oben bleiben und auf dem Punkt landen. Wähle den Modellflugplatz, darunter „F5J-Training“, „F5J kurz“ (ein Durchgang) oder „F5J-Wettbewerb“ (vier Durchgänge), und als Wetter am besten „Thermiktag“.

![F5J am Modellflugplatz](docs/images/f5j.jpg)

1. Nach dem Startsignal laufen die zehn Minuten Rahmenzeit. Die Leertaste gibt Vollgas und wirft das Modell, am Sender der Gasknüppel nach vorn.
2. Der Motor läuft nur einmal und höchstens 30 s. Die Leertaste oder Gas zurück stellt ihn ab. Unter 3 s Laufzeit kosten 100 Strafpunkte.
3. Als Starthöhe zählt die größte Höhe bis 10 s nach dem Abstellen. Jeder Meter kostet einen halben Punkt, über 200 m jeder weitere drei.
4. Jede volle Flugsekunde bringt einen Punkt. Nach acht Minuten ertönt ein Signal, die letzten zehn Sekunden werden angezählt.
5. Für die Landung gibt es 50 Punkte bis 1 m neben dem roten Punkt und je Meter 5 weniger. Gemessen wird an der Nase, wenn das Modell liegt. Die Ringe zeigen 1, 5 und 10 m. Nach dem Ende der Rahmenzeit entfallen die Landepunkte; über eine Minute zu spät oder mehr als 75 m daneben gibt null.

Der Beste eines Durchgangs bekommt 1000 Punkte, die anderen anteilig. **Die Gegner** starten gleichzeitig neben dir mit demselben Flugzeug und fliegen in genau derselben Luft. Wo einer kreist und steigt, steigt es auch für dich. Sie wissen allerdings, wo in ihrer Sichtweite Thermik steht. In der Wertung sind Vario, Flugdaten und INAV aus, weil die Regeln sie verbieten.

Die Zahlen kommen aus der Klassentabelle von da3Dalus (`game/competitions/mission_classes.json`, FAI Sporting Code, Section 4, Volume F5 Electric, Ausgabe 2025). Vereinfacht sind: 15 s Vorbereitung, vier statt mindestens sechs Piloten je Gruppe, kein Stechen, keine Prüfung von Startrichtung, Landerichtung und Sicherheitszonen, und Modelle stoßen nicht zusammen. Der Regeltext sagt nicht ausdrücklich, ob die drei Punkte nur für die Meter über 200 gelten; so ist es hier gerechnet.

## Sender mit EdgeTX

1. Am Sender ein Modell ohne Mischer verwenden: ein Kanal je Funktion. Delta- und V-Leitwerk-Mischer rechnet die Simulation selbst.
2. Sender einschalten, per USB-Datenkabel anschließen, am Sender „USB Joystick“ wählen. Simulation über `Testflug starten.command` öffnen: Das Skript setzt `SDL_JOYSTICK_MFI=0`, ohne diese Einstellung findet Godot den Sender auf dem Mac nicht.
3. Im Menü „Sender einrichten“ und den Anweisungen folgen. Reihenfolge und Richtung der Kanäle werden dabei erkannt, das Profil bleibt gespeichert.

Funktionen müssen auf den Kanälen 1 bis 8 liegen. Die Kanäle ab 9 sendet EdgeTX als Tasten. Expo und Dual Rate aus dem Sender wirken unverändert.

## FPV und Head-Tracking

![FPV-Kamera](docs/images/fpv.jpg)

Taste C wechselt bis zur FPV-Kamera. „FPV-Kamera einstellen“ im Menü legt je Flugzeug fest, wo der Drehpunkt sitzt, wie weit die Linse davor liegt, wie die Kamera eingebaut ist und wie groß ihr Bildwinkel ist. Für die Servos sind Tempo und Anschläge nach links, rechts, oben und unten einstellbar. Am Anschlag bleibt die Kamera stehen. Das Bild im Hintergrund zeigt jede Änderung sofort.

### Schiebefaden

![Schiebefaden, das Flugzeug schiebt](docs/images/schiebefaden.jpg)

Vor der FPV-Kamera hängt ein roter Faden wie auf der Haube eines Segelflugzeugs. Liegt er über dem schwarzen Draht, fliegt das Modell sauber. Weht er zur Seite, schiebt es. Weht er nach rechts, hilft Seitenruder nach links oder etwas mehr Querruder nach rechts, und umgekehrt. Taste B schaltet ihn ein und aus, die Wahl bleibt gespeichert.

Der Faden folgt der Luft an seinem Platz: Schiebewinkel, Drehung des Modells und Böen gehen ein. Nicht berücksichtigt sind der Propellerstrahl und die Umströmung des Rumpfs, die den Ausschlag am echten Modell verändern. Er bewegt sich nur seitlich, als läge er auf der Haube. Der Anstellwinkel ist daran nicht abzulesen.

Head-Tracking kommt über den Sender:

1. Die Brille mit dem Trainer-Eingang des Senders verbinden.
2. Im Mischer Schwenken und Neigen auf zwei freie Kanäle zwischen 1 und 8 legen, Quelle `TR1`, `TR2` und so weiter. EdgeTX sendet im klassischen USB-Modus nur diese Kanäle stufenlos ([Quelltext](https://github.com/EdgeTX/edgetx/blob/v2.12.6/radio/src/usb_joystick.cpp#L592-L622)).
3. „Sender einrichten“ noch einmal durchlaufen. Die letzten beiden Schritte lernen die Kopfkanäle.

„Drehung bei 100 % Kanal“ muss zu dem passen, was die Brille bei vollem Kanal meldet. Am Platz stehend lenkt der Kopf den Blick ohne Servogrenzen. Mit einer echten Brille ist das noch nicht erprobt.

## Mit INAV fliegen

![INAV im Menü](docs/images/inav.jpg)

Je Flugzeug lässt sich im Menü „Mit INAV fliegen“ einschalten. Dann steuert die echte INAV-Firmware das Modell: Sie bekommt Lage, Drehraten, Beschleunigung, GPS, Luftdruck und Fahrt aus der Simulation und gibt Ruder und Gas zurück. Voraussetzung ist der [INAV Configurator](https://github.com/iNavFlight/inav-configurator/releases) ab Version 8 in „Programme“, er bringt INAV als Programm für den Mac mit. Geprüft ist INAV 8.0.1.

- Der erste Start mit einem Flugzeug dauert etwa zehn Sekunden, weil INAV eingerichtet wird und seine Sensoren abgleicht. Bis dahin steht das Flugzeug still.
- Die Modi liegen auf den Tasten 1 bis 6. Am Sender lernt „Sender einrichten“ einen Schalter mit drei Stellungen an: Manuell, Angle, Rückkehr.
- Grundlage ist die Voreinstellung „Airplane with a Tail“ des Configurators. Fluggeschwindigkeit und Reisegas kommen aus dem Flugzeug. Bei kleinen, schnellen Modellen wie BRYAN setzt die Simulation die Reglerwerte herab, sonst schaukeln sich Regler und Flugzeug bei hoher Fahrt auf und zittern. Wie weit, rechnet sie aus Ruderwirkung, Dämpfung und Trägheit bei 2,4-facher Reisegeschwindigkeit. Eigene geladene Einstellungen haben Vorrang.
- **Echtes Flugzeug vergleichen:** In der INAV-Kommandozeile des echten Flugzeugs `diff all` als Textdatei speichern und mit „Einstellungen laden“ übernehmen. Übernommen werden Regler, Raten und Navigation aus dem ersten Profil. Mischer, Schalter und Sensoren bleiben die der Simulation.
- Der INAV Configurator kann sich während des Flugs über TCP mit `127.0.0.1:5760` verbinden. Dort gespeicherte Änderungen bleiben für dieses Flugzeug erhalten.
- **Autotrim:** INAVs Modus SERVO AUTOTRIM lässt sich mit einem Schalter am Sender oder mit Taste 7 einschalten. Geradeaus fliegen, einschalten und gut zwei Sekunden ruhig weiterfliegen: INAV mittelt die Servostellungen und nimmt sie als neue Mitten. Eingeschaltet lassen und neu starten (R) speichert sie, vorher ausschalten verwirft sie. Den Schalter ordnet „Sender einrichten“ zu, bei einem schon eingerichteten Sender mit „Nur Autotrim-Schalter zuordnen“.
- **INAV-Display:** Im FPV-Bild erscheint das Display (OSD), das INAV selbst zeichnet, mit der klassischen Schrift aus dem installierten Configurator. Taste O schaltet es ab, und in den Ansichten von außen an. Die Anordnung lässt sich im Configurator unter „OSD“ ändern. Spannung, Strom und Verbrauch setzt die Simulation ein. Die Höhe zählt INAV ab dem Scharfschalten, beim Start in der Luft also ab der Starthöhe.
- Die Messwerte (`.csv`) enthalten Knüppel, Ruderausschläge nach INAV und den Modus.

Die Einstellungen und das Protokoll liegen im Unterordner `inav` neben den Flugberichten. INAV steht unter GPL 3, läuft als eigenes Programm und ist hier nicht enthalten.

Grenzen: Die Lage bekommt INAV direkt, nicht aus verrauschten Sensoren. Sensorrauschen, Vibrationen und Einbaufehler fehlen also. Der Austausch läuft einmal je Bild. Zwei Fehler von INAV 8.0.1 umgeht die Simulation: Einzelne unfertige Servowerte verwirft sie, und sie startet INAV so, dass beim Lesen der Kanalzuordnung kein Ausgang verloren geht. Die Akkuspannung ist in INAV 8.0.1 fest 16,8 V und der Strom null, Warnungen und Restlaufzeiten von INAV zum Akku stimmen also nicht. Klappen steuert weiter der Pilot, nicht INAV. Mit einem echten INAV-Flugzeug ist noch nichts verglichen.

## Flugzeuge

36 Flugzeuge sind dabei, alle aus den Geometriedokumenten von da3Dalus: Segler wie ALBATROS 4 und SPIRIT 100, Trainer und Kunstflugmodelle wie AVISTAR ELITE und EXTRA 300, Warbirds wie BF109 E und P39 und Nurflügler wie WINDFREAK und ME 163B.

![Alle Flugzeuge](docs/images/flotte.jpg)

Nicht dabei sind vier Modelle, die mit den vorhandenen Daten nicht brauchbar fliegen: AERONCA CHAMP (kein Höhenruder im Dokument), SPECTRE (die Ruder reichen beim angegebenen Schwerpunkt nicht für den Horizontalflug) und VOODOO (kaum Richtungsstabilität, Trägheit geschätzt). Die kleinen Warbirds mit 75 cm Spannweite ziehen mit Motor etwas nach links und brauchen dort Querruder, weil ihre Ruder klein sind und das Drehmoment bei 360 g stark wirkt. LITTLE PLANK III fehlt, weil der Schwerpunkt im Dokument fast auf dem Neutralpunkt liegt und es sich mit geschätzter Trägheit nur mit sehr schneller Reaktion halten lässt. Das sind Befunde über Daten, Schätzungen und Rechenmodell, nicht über die echten Flugzeuge. Ob ein Flugzeug fliegbar ist, prüft `uv run python -m importer.flyability game/aircraft/<name>` mit einem einfachen simulierten Piloten.

### Flugzeuge einlesen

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

Fehlt im Dokument das Fluggewicht, setzt `--mass 0.45` es in Kilogramm.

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

Eigenbewegungen und Taumelschwingung eines Flugzeugs rechnet `uv run python -m importer.flying_qualities <dokument.airplane.json>` ohne Bild und gibt JSON aus. Dazu kommen Abriss, Abfangen, Rollen, Start, Looping und Böen. Mit `--key-figures` entsteht der mit da3Dalus vereinbarte Datensatz mit Einheit, Bedingungen und Kennzeichnung geschätzter Eingaben.

Statt `circuit` (Platzrunde und Absturz) gehen auch `transmitter` (nachgeahmter Sender), `thermal` (Segler im Aufwind), `weather`, `fpv`, `yaw_string` (Schiebefaden), `inav` (Modi und Rückkehr), `inav_display` (INAV-Display und Einstellungen), `inav_autotrim` (Autotrim lernen und speichern), `inav_stall` (INAV nach einem hängenden Bild), `inav_takeoff`, `inav_fleet` (alle Flugzeuge mit INAV), `inav_tremble` (Zittern mit INAV bis Vollgas), `dune` (Soaren an der Düne), `dune_views`, `vario` (Vario-Ton), `f3f` (ganzer Wettbewerb), `f3f_rules` (Kampfrichterregeln), `f3f_rivals` (Computergegner mit allen Seglern), `f5j`, `f5j_rules` und `f5j_rivals` (dasselbe für F5J), `lee`, `lee_rules` und `lee_pilots` (Übung im Lee), `lee_wind` (Wind hinter den Kanten), `surfaces` (Nahaufnahmen), `region_views` und `region_flight` (Karlsruhe), `region_download`, `map` (Übersichtskarte), `places` (eigener Startpunkt und Markierungen), `fleet` (jedes Flugzeug fliegt geradeaus und kurvt, mit `DA3DALUS_FLEET=dardo,bryan` nur diese), `gallery` (Bild jedes Flugzeugs), `loading` (Ladebalken), `loading_often` (viele Ortswechsel hintereinander) und `tour`. Jeder Lauf fliegt selbstständig, prüft das Ergebnis und legt Bilder im angegebenen Ordner ab.

Rechenmodell, Quellen, Vergleich mit da3Dalus und bekannte Grenzen: [docs/flugphysik.md](docs/flugphysik.md).

## Herkunft der Modelldaten

Sechs der sieben mitgelieferten Flugzeuge sind aus den Referenzdokumenten in [da3Dalus](https://github.com/szymansk/da3Dalus) (`aero_kernel/reference`, Apache License 2.0) abgeleitet. BRYAN stammt aus einem digitalisierten Bauplan, seine Massen sind je Baugruppe aus der Konstruktion gerechnet. Für BRYAN ist keine Lizenz festgelegt. Gelände, Bäume, Häuser, Himmel und Klänge entstehen beim Start im Programm.

Das Gebiet Karlsruhe bis Pfinztal beruht auf DGM1, DOM1, LoD2-Gebäuden und Luftbildern: LGL-BW (2026) [Datenlizenz Deutschland – Namensnennung – Version 2.0](https://www.govdata.de/dl-de/by-2-0), [www.lgl-bw.de](https://www.lgl-bw.de), Daten geändert. Die Ortsnamen auf der Karte kommen aus [Wikidata](https://www.wikidata.org) (CC0). Umgerechnet hat sie `regions/karlsruhe.py` (`uv run --group regions python -m regions.karlsruhe <Rohdaten> <Zielordner>`).

Die Oberflächen in `game/textures` sind mit Blender selbst erzeugt, fremde Bilder sind nicht enthalten. Neu berechnen (Blender 5.3):

```bash
blender --background --factory-startup --python textures/make_textures.py -- game/textures
```
