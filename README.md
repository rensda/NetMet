# NetMet

Zeigt die aktuelle Netzwerkbandbreite live in der macOS-Menüleiste: oben Upload, unten Download, jede Sekunde aktualisiert.

Nur für Apple Silicon, ab macOS 13.

## Bauen

Eine laufende Version vorher beenden. Benötigt die Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
rm -rf /Applications/NetMet.app
ditto dist/NetMet.app /Applications/NetMet.app
open /Applications/NetMet.app
```

Ein Klick auf die Anzeige öffnet das Menü. Dort lässt sich anhaken, welche Netzwerkadapter zählen. Neue Adapter zählen automatisch mit.

Unter „Anzeige“ lassen sich Upload und Download getrennt oder zusammen als Summe anzeigen. Unter „Graph“ gibt es vier Designs für den Verlauf der letzten 60 Sekunden (bei Balken der letzten 17), oder nur die Zahlen. „Farbe“ und „Schrift“ ändern das Aussehen der Zahlen, die Farbe gilt auch für den Graphen.

Aus dem Programme-Ordner geöffnet, startet NetMet künftig bei der Anmeldung automatisch mit. Abschalten lässt sich das im Menü unter „Bei Anmeldung starten“.

## Updates

Veröffentlichte Versionen suchen täglich nach Updates und bieten sie zur Installation an ([Sparkle](https://sparkle-project.org)). Ein Punkt neben den Zahlen zeigt ein gefundenes Update an, installiert wird es über das Menü. Jedes Update ist signiert, die App lehnt andere ab. Selbst gebaute Versionen haben keine Update-Funktion.

Einmalig einrichten:

1. Schlüssel erzeugen: `openssl rand -base64 32`
2. Als Repository-Secret `SPARKLE_PRIVATE_KEY` bei GitHub speichern und zusätzlich sicher aufbewahren. Geht der Schlüssel verloren oder ändert er sich, nehmen installierte Apps keine Updates mehr an.

Neue Version veröffentlichen: bei GitHub unter Actions den Workflow „Release“ auf `main` starten und eine höhere Versionsnummer eingeben, zum Beispiel `1.0.1`.

Eine heruntergeladene Version vor dem ersten Start in den Programme-Ordner legen. Die App ist nicht von Apple notarisiert. macOS kann den ersten Start einer heruntergeladenen Version deshalb blockieren; freigeben lässt sie sich in den Systemeinstellungen unter „Datenschutz & Sicherheit“.

## Was gemessen wird

Der Verkehr der angehakten Adapter: WLAN, Ethernet und USB-Tethering, auch im lokalen Netz. Die Einheit (kbit/s, Mbit/s oder Gbit/s) richtet sich nach dem höchsten Wert der letzten 10 Sekunden, bei getrennter Anzeige für Upload und Download einzeln. VPN-Verkehr wird nicht doppelt gezählt.
