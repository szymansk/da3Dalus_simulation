# Flugphysik

## Was gerechnet wird

| Bereich | Modell |
|---|---|
| Flügel und Leitwerke | Streifen mit eigener Anströmung. Die Streifen beeinflussen sich über gebundene und freie Wirbel (Weissinger-Traglinie), damit auch Abwind am Leitwerk und Giermoment aus Querruder. |
| Profile | NeuralFoil-Polaren je Profil über ±180° Anstellwinkel, sieben Reynoldszahlen und bis zu sieben Ruderausschläge. Jenseits des Abrisses gehen sie in die ebene Platte über. |
| Rumpf | Theorie schlanker Körper, dazu Querströmung und Reibung |
| Antrieb | Propeller nach Blattelementtheorie, Motor mit Innenwiderstand und Leerlaufstrom, Akku mit Entladekurve, Drall im Propellerstrahl, Rückdrehmoment, Kreiselmoment |
| Boden | Federnde Räder und Rumpfpunkte mit Reibung, Bodeneffekt, Absturzerkennung |
| Festigkeit | Biegemoment an der Flügelwurzel aus der Luftkraft. Bei bekanntem Bruchmoment bricht der Flügel. |
| Wind | Logarithmisches Profil über der Höhe, von-Karman-Turbulenz, Hangaufwind aus dem Gelände |
| Thermik | Aufwindschläuche nach Allen |

Rechenschritt 1 ms. Auf einem M3 Pro braucht der Flugkern etwa 2 % eines Kerns.

## Quellen

Im Original geprüft:

- Thermik: M. Allen, *Updraft Model for Development of Autonomous Soaring Uninhabited Air Vehicles*, AIAA 2006-1510, [NASA NTRS 20060004052](https://ntrs.nasa.gov/citations/20060004052), Gleichungen 11 bis 18. Der Beiwert k4 stammt aus dem Programm in Anhang B, weil das Profil mit den Werten aus Tabelle 3 am Außenradius nicht verschwindet.
- Propeller: gerechneter 13x8 bei 8000 U/min gegen die Herstellertabelle des APC 13x8E. Standschubbeiwert 0,108 gegen 0,100, Schub null bei Fortschrittsgrad 0,76 gegen 0,755.

Aus dem Gedächtnis umgesetzt und **nicht** im Original nachgeprüft:

- Turbulenzstärken in Bodennähe nach MIL-F-8785C
- Ablöselage am Rumpf nach Hopkins, NACA RM A51C14
- Bodeneffekt nach McCormick
- Entladekurve der LiPo-Zellen

Eigene Schätzungen ohne Quelle: Abklinghöhe des Hangaufwinds (80 m), Massenverteilung für die Trägheitsmomente, Motorleistung und Akkugröße, wenn das Dokument sie nicht nennt, Bremswirkung des Klapppropellers.

## Vergleich mit da3Dalus

Beide Seiten sind Rechnungen, keine Flugmessungen. Erzeugt mit `uv run python -m importer.compare_with_da3dalus <flugzeug>`, Stand 25.12.2026, jeweils Simulation / da3Dalus.

| Flugzeug | Abrissgeschwindigkeit m/s | Neutralpunkt m | Größtes Gleitverhältnis | Nullwiderstand | Richtungsstabilität 1/rad |
|---|---|---|---|---|---|
| EXTRA_300_EP | 7,9 / 7,5 | 0,265 / 0,259 bis 0,270 | 11,3 / 12,2 | 0,023 / 0,018 | 0,130 / 0,102 bis 0,105 |
| FORCE_5 | 5,1 / 5,1 | 0,432 / 0,395 bis 0,414 | 19,3 / 20,2 | 0,023 / 0,015 | 0,002 / 0,010 bis 0,012 |
| SONAS_40 | 9,4 / 8,9 | 0,386 / 0,373 bis 0,385 | 12,9 / 13,1 | 0,021 / 0,015 | 0,078 / 0,081 bis 0,083 |
| ULTRA_MINI_STICK | 6,5 / 5,7 | 0,170 / 0,161 bis 0,173 | 11,7 / 10,7 | 0,023 / 0,019 | 0,048 / 0,045 bis 0,046 |
| DARDO | 7,2 / 6,9 | 0,447 / 0,439 bis 0,457 | 22,1 / 20,4 | 0,016 / 0,012 | 0,036 / 0,039 bis 0,040 |

Auffällig: Der Nullwiderstand liegt durchweg höher als in da3Dalus. FORCE_5 ist in der Simulation deutlich weniger richtungsstabil und der Neutralpunkt liegt 18 mm weiter hinten. Die Ursache ist nicht geklärt. STING_RAY steht nicht in der da3Dalus-Datenbank und ist unverglichen.

## Bekannte Grenzen

- Keine Messung an einem echten Flugzeug. Die Simulation zeigt Tendenzen, sie ersetzt keine Freigabe zum Erstflug.
- Das Biegemoment zieht die Entlastung durch die Flügelmasse nicht ab und ist daher zu hoch.
- Nur die Biegung an der Flügelwurzel kann zum Bruch führen. Torsion, Leitwerke, Rumpf und Flattern fehlen.
- Kein dynamischer Abriss mit Hysterese, kein P-Faktor. Trudeln ist nur grob wiedergegeben.
- Die Trägheitsmomente sind geschätzt, damit auch die Trägheit um alle Achsen im Kunstflug.
- Bäume und Häuser bremsen den Wind nicht und erzeugen keine Wirbel.
