# NetMet

Zeigt Netzwerkbandbreite, CPU, RAM und Stromverbrauch live in der macOS-Menüleiste.

Nur für Apple Silicon, ab macOS 13.

## Installieren

**[NetMet.dmg herunterladen](https://github.com/rensda/NetMet/releases/latest/download/NetMet.dmg)** (immer die neueste Version)

1. DMG öffnen und NetMet auf den Ordner „Applications“ ziehen.
2. NetMet aus dem Programme-Ordner öffnen.

Die App ist nicht von Apple notarisiert. macOS kann den ersten Start deshalb blockieren; freigeben lässt sie sich in den Systemeinstellungen unter „Datenschutz & Sicherheit“.

Zu jeder neuen Version gibt es eine DMG. Alle Versionen stehen unter [Releases](https://github.com/rensda/NetMet/releases).

## Bedienung

Ein Klick auf die Anzeige öffnet das Menü. Ganz oben stehen dort die genauen Werte. Darunter lässt sich anhaken, welche Netzwerkadapter zählen. Neue Adapter zählen automatisch mit.

Unter „In der Menüleiste“ lassen sich Bandbreite, CPU, RAM und Strom einzeln ein- und ausschalten. Unter „Aktualisierung“ lässt sich einstellen, wie oft gemessen wird, von zweimal pro Sekunde bis alle 10 Sekunden.

Reicht der Platz in der Menüleiste nicht, blendet macOS die Anzeige aus. Dann NetMet im Programme-Ordner noch einmal öffnen: Das Menü erscheint an der Maus, und einzelne Werte lassen sich ausschalten.

Unter „Upload und Download“ lassen sich Upload und Download getrennt oder zusammen als Summe anzeigen. Unter „Graph“ gibt es vier Designs für den Verlauf der letzten 60 Messungen (bei Balken der letzten 17), oder nur die Zahlen. „Farbe“ und „Schrift“ ändern das Aussehen der Zahlen, die Farbe gilt auch für den Graphen.

Aus dem Programme-Ordner geöffnet, startet NetMet künftig bei der Anmeldung automatisch mit. Abschalten lässt sich das im Menü unter „Bei Anmeldung starten“.

## Updates

Veröffentlichte Versionen suchen täglich nach Updates und bieten sie zur Installation an ([Sparkle](https://sparkle-project.org)). Ein Punkt neben den Zahlen zeigt ein gefundenes Update an, installiert wird es über das Menü. Jedes Update ist signiert; die App prüft die Signatur vor dem Entpacken und lehnt andere ab. Selbst gebaute Versionen haben keine Update-Funktion.

## Was gemessen wird

**Bandbreite:** Der Verkehr der angehakten Adapter: WLAN, Ethernet und USB-Tethering, auch im lokalen Netz. Die Einheit (kbit/s, Mbit/s oder Gbit/s) richtet sich nach dem höchsten Wert der letzten 10 Sekunden, bei getrennter Anzeige für Upload und Download einzeln. VPN-Verkehr wird nicht doppelt gezählt.

**CPU:** Die Auslastung aller Kerne zusammen.

**RAM:** Belegter Speicher wie in der Aktivitätsanzeige, also ohne Dateicache.

**Strom:** Der Blitz zeigt, was der ganze Mac gerade verbraucht. Der Stecker erscheint, sobald ein Netzteil angeschlossen ist, und zeigt, wie viel Watt über das Kabel ankommen. Davon versorgt ein Teil den Mac, der Rest lädt den Akku; diese Ladeleistung steht im Menü. Die Werte kommen aus einer Schnittstelle, die Apple nicht dokumentiert.

## Architektur

[![Architektur von NetMet](docs/architecture.drawio.svg)](docs/architecture.drawio.svg)

Das Bild lässt sich in [draw.io](https://app.diagrams.net) öffnen und bearbeiten. Es wird bei jeder Änderung am Aufbau mit aktualisiert: `docs/architecture.drawio` ändern, dann mit `docs/render.mjs` neu zeichnen (braucht `mxgraph@4.2.2` und Playwright).

## Selbst bauen

Eine laufende Version vorher beenden. Benötigt die Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
rm -rf /Applications/NetMet.app
ditto dist/NetMet.app /Applications/NetMet.app
open /Applications/NetMet.app
```

## Neue Version veröffentlichen

Einmalig einrichten:

1. Schlüssel erzeugen: `openssl rand -base64 32`
2. Als Repository-Secret `SPARKLE_PRIVATE_KEY` bei GitHub speichern und zusätzlich sicher aufbewahren. Geht der Schlüssel verloren oder ändert er sich, nehmen installierte Apps keine Updates mehr an.

**Automatisch:** Der Workflow „Daily“ läuft täglich um 3:17 Uhr UTC. Hat sich die App seit dem letzten Release geändert und sind Sicherheitsprüfung und alle Tests grün, veröffentlicht er `main` als neue Version und erhöht dabei die letzte Stelle der Nummer. Ist etwas rot, erscheint nichts.

**Von Hand:** Für einen größeren Versionssprung bei GitHub unter Actions den Workflow „Release“ auf `main` starten und eine höhere Versionsnummer eingeben, zum Beispiel `1.1.0`.

Beide Wege bauen App und DMG, signieren das Update und veröffentlichen alles als Release.

## Sicherheitsprüfung

Der Workflow „Security“ läuft täglich und bei jedem Pull Request, nur mit Open-Source-Werkzeugen:

- [OSV-Scanner](https://github.com/google/osv-scanner): bekannte Schwachstellen in den Abhängigkeiten
- [Gitleaks](https://github.com/gitleaks/gitleaks): Schlüssel und Passwörter in der Git-Historie
- [zizmor](https://github.com/zizmorcore/zizmor): unsichere Einstellungen in den Workflows
- [Clang Static Analyzer](https://clang-analyzer.llvm.org) und AddressSanitizer: Speicherfehler im Code

Ergebnisse stehen bei GitHub unter Actions. In öffentlichen Repositories schaltet GitHub zeitgesteuerte Workflows nach 60 Tagen ohne Aktivität ab; dann unter Actions den Workflow „Daily“ wieder einschalten.

## Lizenz

Copyright © 2026 Rene Leitner. NetMet ist Open Source unter der [GNU General Public License, Version 3](LICENSE): Jeder darf es nutzen, ändern und weitergeben. Wer eine geänderte Version weitergibt, muss ihren Quellcode unter derselben Lizenz mitliefern.

Für Updates nutzt NetMet [Sparkle](https://github.com/sparkle-project/Sparkle), ebenfalls Open Source ([Lizenz](https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE)). Beide Lizenztexte liegen der App bei.
