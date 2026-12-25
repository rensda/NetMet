# NetMet

Zeigt die aktuelle Netzwerkbandbreite live in der macOS-Menüleiste: oben Upload, unten Download, jede Sekunde aktualisiert.

Nur für Apple Silicon, ab macOS 13.

## Bauen

Benötigt die Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
cp -R dist/NetMet.app /Applications/
open /Applications/NetMet.app
```

Ein Klick auf die Anzeige öffnet das Menü mit „Bei Anmeldung starten“ und „NetMet beenden“.

## Was gemessen wird

Der gesamte Verkehr über WLAN, Ethernet und USB-Tethering, also auch im lokalen Netz. Angaben in Byte pro Sekunde (1 MB = 1.000.000 Byte). VPN-Verkehr wird nicht doppelt gezählt.
