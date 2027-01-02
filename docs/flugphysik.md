# Flugphysik

## Was gerechnet wird

| Bereich | Modell |
|---|---|
| Flügel und Leitwerke | Streifen mit eigener Anströmung. Die Streifen beeinflussen sich über gebundene und freie Wirbel (Weissinger-Traglinie), damit auch Abwind am Leitwerk und Giermoment aus Querruder. |
| Profile | NeuralFoil-Polaren je Profil über ±180° Anstellwinkel, zwölf Reynoldszahlen und bis zu sieben Ruderausschläge. Jenseits des Abrisses gehen sie in die ebene Platte über. |
| Abriss | Die Ablösung folgt dem Anstellwinkel um 4,5 Flügeltiefen verzögert. Schnelles Ziehen bringt kurz mehr Auftrieb, das Wiederanlegen dauert länger. |
| Rumpf | Theorie schlanker Körper, dazu Querströmung und Reibung |
| Antrieb | Propeller nach Blattelementtheorie, Motor mit Innenwiderstand und Leerlaufstrom, Akku mit Entladekurve, Drall im Propellerstrahl, Strahl folgt der Anströmung statt der Motorachse, Rückdrehmoment, Kreiselmoment, einseitiger Schub bei schräger Anströmung (P-Faktor) |
| Boden | Federnde Räder und Rumpfpunkte mit Reibung, unebene Grasnarbe (auf der Piste glatter), Bodeneffekt, Absturzerkennung |
| Festigkeit | Biegemoment an der Flügelwurzel aus der Luftkraft, abzüglich der Massenkraft des Flügels. Bei bekanntem Bruchmoment bricht der Flügel. |
| Wind | Logarithmisches Profil über der Höhe, von-Karman-Turbulenz. Hügel: Potentialströmung über dem Gelände mit Ablöseblase hinter steilen Hängen |
| Thermik | Aufwindschläuche nach Allen |

Rechenschritt 1 ms. Auf einem M3 Pro braucht der Flugkern etwa 2 % eines Kerns.

## Quellen

Im Original geprüft:

- Hügelumströmung: lineare Potentialströmung, für jede Windrichtung mit einer Fourier-Transformation über das ganze Gelände gelöst. Jede Welle des Geländes klingt mit ihrer eigenen Länge nach oben ab, deshalb reicht der Aufwind eines großen Hangs höher als der einer Düne. Für einen Hügel der Form H / (1 + (x/L)²) stimmt das Ergebnis auf 1 % mit der exakten Lösung überein (Test im Flugkern).
- Ablösung hinter dem Kamm: Die Strömung folgt höchstens einem Gefälle von 14°, nach Kroy, Sauermann und Herrmann, [arXiv cond-mat/0101380](https://arxiv.org/abs/cond-mat/0101380). Hier als gerade Linie statt als Polynom.
- Vergleich für die Düne: Die Simulation gibt in 2 m Höhe am Kamm das 1,5-Fache des Windes am Strand. Für Vordünen von 6 bis 10 m Höhe nennt eine Arbeit der [Universität Amsterdam](https://dare.uva.nl/id/21a48a34-8032-4ae1-900f-6e519e84285b) bei auflandigem Wind 110 bis 150 % (nur die Zusammenfassung gelesen). Die Düne hier ist mit 17 m höher.
- Thermik: M. Allen, *Updraft Model for Development of Autonomous Soaring Uninhabited Air Vehicles*, AIAA 2006-1510, [NASA NTRS 20060004052](https://ntrs.nasa.gov/citations/20060004052), Gleichungen 11 bis 18. Der Beiwert k4 stammt aus dem Programm in Anhang B, weil das Profil mit den Werten aus Tabelle 3 am Außenradius nicht verschwindet.
- Propeller: gerechneter 13x8 bei 8000 U/min gegen die Herstellertabelle des APC 13x8E. Standschubbeiwert 0,108 gegen 0,100, Schub null bei Fortschrittsgrad 0,76 gegen 0,755.

Aus dem Gedächtnis umgesetzt und **nicht** im Original nachgeprüft:

- Turbulenzstärken in Bodennähe nach MIL-F-8785C
- Ablöselage am Rumpf nach Hopkins, NACA RM A51C14
- Bodeneffekt nach McCormick
- Entladekurve der LiPo-Zellen
- Dynamischer Abriss nach der Idee von Goman und Khrabrov, Zeitkonstante 4,5 Tiefen

Eigene Schätzungen ohne Quelle: Propellerdurchmesser aus der Masse (an vier bekannten Propellern ausgerichtet), 2° Seitenzug des Motors bei Modellen mit Leitwerk, Rückströmung (20 %) und Turbulenz (15 % des Windes) in der Ablöseblase, Rauigkeitslänge für Wind vom Meer (0,5 mm), Massenverteilung für die Trägheitsmomente, Motorleistung und Akkugröße, wenn das Dokument sie nicht nennt, Bremswirkung des Klapppropellers, Höhe der Bodenwellen (3 mm auf der Piste, 10 mm daneben).

## Vergleich mit da3Dalus

Beide Seiten sind Rechnungen, keine Flugmessungen. Erzeugt mit `uv run python -m importer.compare_with_da3dalus <flugzeug>`, Stand 25.12.2026, jeweils Simulation / da3Dalus.

| Flugzeug | Abrissgeschwindigkeit m/s | Neutralpunkt m | Größtes Gleitverhältnis | Richtungsstabilität 1/rad |
|---|---|---|---|---|
| EXTRA_300_EP | 8,0 / 7,5 | 0,266 / 0,259 bis 0,270 | 11,3 / 12,2 | 0,130 / 0,102 bis 0,105 |
| FORCE_5 | 5,1 / 5,1 | 0,434 / 0,395 bis 0,414 | 19,6 / 20,2 | 0,005 / 0,010 bis 0,012 |
| SONAS_40 | 9,4 / 8,9 | 0,386 / 0,373 bis 0,385 | 13,1 / 13,1 | 0,078 / 0,081 bis 0,083 |
| ULTRA_MINI_STICK | 6,1 / 5,7 | 0,170 / 0,161 bis 0,173 | 11,8 / 10,7 | 0,047 / 0,045 bis 0,046 |
| DARDO | 7,2 / 6,9 | 0,448 / 0,439 bis 0,457 | 22,5 / 20,4 | 0,037 / 0,039 bis 0,040 |

STING_RAY steht nicht in der da3Dalus-Datenbank und ist unverglichen.

Neuer Vergleich über 36 Flugzeuge am 27.12.2026 (Simulation v0.17.0, da3Dalus `e581dc4c`): Die Abrissgeschwindigkeit liegt bei 35 Flugzeugen höchstens 10 % auseinander, das größte Gleitverhältnis ohne Fahrwerk bei 31. Das Stabilitätsmaß liegt bei 17 in der Spanne von da3Dalus und bei 19 darüber. Gründe sind der Dickenfaktor der AVL-Rechnung von da3Dalus, der Auftriebsbeiwert und die Schwerpunkthöhe des Vergleichs und die Profildaten bei kleiner Reynoldszahl. Ein Rest bis etwa 5 % der Flügeltiefe ist nicht erklärt ([Zerlegung](https://github.com/szymansk/da3Dalus_simulation/issues/2#issuecomment-8129956523)).

Die Höhe des Schwerpunkts nennt kein Bauplan. Nur bei ULTRA_STICK_120 ist sie gemessen, bei BRYAN folgt sie aus den Massen der Teile, sonst ist sie geschätzt oder angenommen. Sie wirkt vor allem bei hohem Auftrieb auf die Längsstabilität.

## Auftrieb und Widerstand

Höchstauftrieb aus demselben Lauf. Der Auftriebsanstieg ist auf beiden Seiten aus dem Auftrieb bei 0° und 4° gebildet, bei der Geschwindigkeit des geringsten Widerstands (`uv run python -m importer.compare_lift_with_da3dalus <flugzeug>`). Das Wirbelgitter von AeroSandbox rechnet reibungsfrei, ohne Rumpf und bei der Reisegeschwindigkeit.

| Flugzeug | Höchstauftriebsbeiwert Simulation / da3Dalus | Auftriebsanstieg 1/rad Simulation / da3Dalus | Wirbelgitter |
|---|---|---|---|
| EXTRA_300_EP | 1,00 / 1,11 | 5,5 / 6,4 | 4,7 |
| FORCE_5 | 1,32 / 1,30 | 5,1 / 5,3 | 5,4 |
| SONAS_40 | 1,07 / 1,17 | 4,6 / 5,3 | 4,6 |
| ULTRA_MINI_STICK | 1,03 / 1,13 | 4,1 / 4,5 | 4,2 |
| DARDO | 1,16 / 1,23 | 5,2 / 5,4 | 5,4 |

- da3Dalus rechnet den Auftrieb mit AeroBuildup. Laut dessen Dokumentation fehlt dort der Abwind des Flügels am Leitwerk; hier ist er enthalten. Das erklärt einen Teil des Unterschieds, der Rest ist offen.
- Beim gleichen Auftrieb liegt der Widerstand bei EXTRA_300_EP, FORCE_5 und SONAS_40 im Reiseflug (Auftriebsbeiwert 0,4 bis 0,8) höchstens 11 % auseinander. ULTRA_MINI_STICK und DARDO haben hier bei hohem Auftrieb bis zu 19 % weniger Widerstand. Nahe null Auftrieb liegt die Simulation 8 bis 12 % höher (symmetrische Profile und SONAS_40).
- Der Nullwiderstand von da3Dalus ist der Scheitel einer angepassten Parabel und nicht mit dem kleinsten Widerstand hier vergleichbar.

## Vergleich im Schiebeflug

Gegen das Wirbelgitterverfahren von AeroSandbox, ohne Rumpf, jeweils Flugkern / Wirbelgitter in 1/rad. Erzeugt mit `uv run python -m importer.compare_with_vortex_lattice <dokument>`.

| Flugzeug | Anstellwinkel | Gieren | Rollen |
|---|---|---|---|
| FORCE_5 | 0° | +0,017 / +0,012 | -0,211 / -0,207 |
| FORCE_5 | 6° | -0,011 / -0,017 | -0,231 / -0,244 |
| EXTRA_300_EP | 0° | +0,152 / +0,139 | -0,024 / -0,021 |
| EXTRA_300_EP | 6° | +0,152 / +0,140 | -0,095 / -0,067 |
| DARDO | 0° | +0,043 / +0,039 | -0,057 / -0,054 |
| DARDO | 6° | +0,040 / +0,034 | -0,087 / -0,101 |

Damit ist die schwache Richtungsstabilität von FORCE_5 erklärt: Das Seitenleitwerk wirkt wie erwartet, aber die starke V-Form des Flügels dreht die Nase mit steigendem Auftrieb aus dem Wind. Das unabhängige Verfahren zeigt dasselbe. da3Dalus nennt 0,010 bis 0,012, das passt zu kleinem Auftrieb.

## Bekannte Grenzen

- Keine Messung an einem echten Flugzeug. Die Simulation zeigt Tendenzen, sie ersetzt keine Freigabe zum Erstflug.
- Die Entlastung der Flügelwurzel rechnet mit geschätzter Flügelmasse (30 % der Flugmasse), wenn das Dokument keine nennt.
- Nur die Biegung an der Flügelwurzel kann zum Bruch führen. Torsion, Leitwerke, Rumpf und Flattern fehlen.
- Der dynamische Abriss ist eine einfache Verzögerung, der Ablösewirbel an der Nase fehlt. Trudeln ist nur grob wiedergegeben.
- Die Trägheitsmomente sind geschätzt, damit auch die Trägheit um alle Achsen im Kunstflug. Die Schätzung ist auf die gemessenen Werte des Ultra Stick 120 (NASA) abgestimmt. Bei BRYAN mit gerechneten Trägheiten aus der Konstruktion läge sie beim Rollen noch um mehr als das Doppelte zu hoch. Nennt das Dokument Trägheiten je Baugruppe (Format 8), nimmt der Import diese.
- Die Querruderwirkung liegt beim Ultra Stick 120 (17 m/s, Re rund 450.000) 19 bis 24 % unter dem Windkanal: Rollmoment 0,0125 gegen 0,0155 bei 5° und 0,048 bis 0,050 gegen 0,0634 bei 25°. Für kleine Modelle mit Re um 50.000 fehlt eine Messung.
- Die Dämpfung der Taumelschwingung ist nicht bestätigt: rund 0,14 gegen 0,33 im Flug am Ultra Stick 25e. Verglichen wurde mit einem verkleinerten Ultra Stick 120, weil es vom 25e kein Dokument gibt. Für 0,33 müsste die Gierdämpfung dreimal so groß sein, wie sie aus Größe und Hebelarm des Seitenleitwerks folgt.
- Die Hügelumströmung ist linear gerechnet. Bei Hängen über etwa 20° sind Aufwind und Windzunahme nur Näherungen.
- Das Lee hinter der „Hangkante im Mittelgebirge“ (Lee-Hang bis etwa 40°) beruht auf dieser linearen Rechnung und der geschätzten Ablöseblase. Bei 8 m/s Wind sinkt die Luft dort mit rund 2 m/s, dicht am Boden strömt sie schwach zurück. Ein echter Rotor pulsiert und kann stärker sein; gemessen ist hier nichts.
- Kleine Segler hängen stark an der Annahme, wann die Grenzschicht umschlägt (Kritikalität 9, saubere Oberfläche und ruhige Luft). An einem Übungsmodell mit 1,5 m Spannweite und RG 15 stieg mit Kritikalität 4 die Querruderwirkung bei 12 m/s um 60 %, das Stabilitätsmaß von 9 auf 14 % und die Gleitzahl bei 12 m/s von 16 auf 18.
- Ein Seitenleitwerk wirkt stärker, wenn Rumpf oder Höhenleitwerk seinen Fuß abschließen. Am dicken Rumpf ist diese Spiegelung auf den Windkanalwert des Ultra Stick 120 abgestimmt (75 %), an einem dünnen Rumpfstab mit Höhenleitwerk am Fuß auf ein Wirbelgitter (45 %). Dazwischen wird nach der Rumpfhöhe geschätzt.
- Winglets rechnet der Kern mit eigenen Streifen, als eigene Fläche oder als hochgebogene Flügelspitze. Ihre Reynoldszahl liegt meist unter 30.000, dort sind die Profildaten unsicher.
- Bäume und Häuser bremsen den Wind nicht und erzeugen keine Wirbel.
