# NetMet

Zeigt Netzwerkbandbreite, Festplatte, CPU, RAM, GPU, Temperaturen, Lüfter und Stromverbrauch live in der macOS-Menüleiste und in der Taskleiste von Windows 11.

![Die neun Designs von NetMet mit Icons, jeweils mit Werten für Netzwerk, Festplatte, CPU, GPU, RAM, Lüftern und Strom](docs/display.png)

Auf dem Mac nur für Apple Silicon, ab macOS 13.

## Installieren

### macOS

**[NetMet.dmg herunterladen](https://github.com/rensda/NetMet/releases/latest/download/NetMet.dmg)** (immer die neueste Version)

1. DMG öffnen und NetMet auf den Ordner „Applications“ ziehen.
2. NetMet aus dem Programme-Ordner öffnen.

Die App ist nicht von Apple notarisiert. macOS kann den ersten Start deshalb blockieren; freigeben lässt sie sich in den Systemeinstellungen unter „Datenschutz & Sicherheit“.

### Windows 11

**[NetMet.msi herunterladen](https://github.com/rensda/NetMet/releases/latest/download/NetMet.msi)** (immer die neueste Version)

Ein Doppelklick auf die MSI installiert NetMet und startet es danach. Administratorrechte sind nicht nötig, installiert wird nur für den angemeldeten Benutzer.

Die MSI ist nicht mit einem von Microsoft anerkannten Zertifikat signiert. SmartScreen kann deshalb warnen; dann „Weitere Informationen“ und „Trotzdem ausführen“ wählen. Ist Smart App Control eingeschaltet, kann Windows NetMet ganz blockieren.

### Alle Versionen

Zu jeder neuen Version gibt es eine DMG und eine MSI. Alle Versionen stehen unter [Releases](https://github.com/rensda/NetMet/releases).

## Bedienung

Ein Klick auf die Anzeige öffnet den Leistungsmonitor. Ein Klick daneben oder Esc schließt ihn wieder.

**Anpinnen:** Der Knopf mit der Nadel unten rechts lässt das Fenster geöffnet, auch wenn woanders geklickt wird. Es bleibt dann vor den anderen Fenstern und lässt sich an jeder freien Stelle mit der Maus verschieben, zum Beispiel im Diagramm. Ein Klick auf die Anzeige oder Esc schließt es weiterhin, ein zweiter Klick auf die Nadel löst es. NetMet merkt sich die Nadel, öffnet das Fenster aber immer bei der Anzeige und nach einem Neustart nicht von selbst.

**Größe ändern:** Das Fenster lässt sich an jeder Ecke und jedem Rand größer oder kleiner ziehen, zwei kurze Striche markieren die Ecke mit dem meisten Platz. Der Knopf neben „NetMet beenden“ maximiert es auf den ganzen Bildschirm, frei bleiben nur Taskleiste oder Menüleiste und Dock. Ein zweiter Klick stellt die vorige Größe wieder her. Den zusätzlichen Platz bekommt vor allem das Diagramm, die Schrift bleibt gleich groß. NetMet merkt sich Größe und Maximierung, auch nach einem Neustart. Die kleinste Größe ist 640 × 400 Punkte.

![Der Leistungsmonitor von NetMet auf dem Mac mit Beispieldaten, links hell mit der Bandbreite der letzten Minute, rechts dunkel mit CPU und Temperatur der letzten 60 Minuten, jeweils mit Min und Max über dem Diagramm](docs/panel.png)

Größer gezogen bekommt jeder Verlauf mehr Platz, hier die Auslastung der einzelnen Kerne:

![Der größer gezogene Leistungsmonitor auf dem Mac mit Beispieldaten, dunkel, mit eigenem Verlauf für jeden der zwölf CPU-Kerne](docs/panel-large.png)

- **Oben** steht je Gerät ein Reiter mit aktuellem Wert und kleinem Verlauf.
- **In der Mitte** zeigt ein Diagramm den Verlauf des gewählten Geräts. Wie weit er zurückreicht, steht darüber zur Auswahl: 1, 5, 15, 30 oder 60 Minuten, 24 Stunden oder 7 Tage. Das gilt auch für die kleinen Verläufe in den Reitern. Die Zeile über dem Diagramm nennt zu jeder Kurve den kleinsten und den größten Messwert in diesem Zeitraum. Steht die Maus im Diagramm, erscheinen die Werte zu diesem Zeitpunkt.
- **Neben dem Titel „CPU“** lässt sich von „Gesamt“ auf „Kerne“ umschalten. Dann zeigt jeder Kern seine eigene Auslastung mit eigenem Verlauf im gewählten Zeitraum. Steht die Maus in einem der Verläufe, zeigen alle Kerne die Werte zu diesem Zeitpunkt. Kleinsten und größten Messwert nennt nur „Gesamt“. Unter Windows wählt „CPU“ oder „CPU Package“ daneben, welche Temperatur das Diagramm zeigt.
- **Neben dem Titel „Netzwerk“** lässt sich von „Bandbreite“ auf „Qualität“ umschalten. Dann hat jeder angehakte und verbundene Adapter eine eigene Zeile mit Linkgeschwindigkeit, Paketverlust und Fehlern, bei WLAN auch mit Signalstärke in dBm und unter Windows mit wiederholten Paketen, jeweils mit Verlauf im gewählten Zeitraum. Steht die Maus in einem der Verläufe, zeigen alle die Werte zu diesem Zeitpunkt.
- **Neben dem Titel „Festplatte“** lässt sich von „Durchsatz“ auf „Zustand“ umschalten. Dann hat jedes Laufwerk eine eigene Zeile: Temperatur mit Verlauf im gewählten Zeitraum, Verschleiß in Prozent und die Datenmenge, die es in seinem ganzen Leben geschrieben hat. Warnt ein Laufwerk selbst, etwa weil es nur noch lesbar ist, steht das orange unter seinem Namen. Meldet kein Laufwerk etwas, fehlt die Auswahl.
- **Beim Reiter „Kühlung“** stehen oben die Temperaturen, auch die der wärmsten SSD und unter Windows die jedes RAM-Riegels, darunter hat jeder Lüfter und die Pumpe einer Wasserkühlung eine eigene Zeile: Name, Verlauf, Drehzahl und rechts der Schalter für die Leiste. Ein Klick auf den Namen ändert ihn: Enter speichert, Tab speichert und springt zum nächsten Lüfter, Esc bricht ab, ein leerer Name stellt den ursprünglichen wieder her. Das Auge am Ende der Zeile blendet einen Lüfter überall aus; über „ausgeblendete anzeigen“ oben in der Liste kommt er zurück. Der Reiter erscheint nur, wenn das Gerät Drehzahlen meldet.
- **Beim Reiter „Strom“** steht auf Geräten mit Akku, wie lange er noch reicht, in welchem Zustand er ist und wie viele Ladezyklen er hinter sich hat. Den Reiter gibt es unter Windows nur mit Akku.
- **Darunter** stehen die genauen Werte und die Einstellungen des Geräts, zum Beispiel welche Netzwerkadapter und welche Laufwerke zählen. Neue Adapter und Laufwerke zählen automatisch mit.
- **Unten** führen „Aussehen“, „Einheiten“, „Overlay“ und „System“ zu den übrigen Einstellungen. Ein zweiter Klick führt zurück zum Diagramm.

Unter „System“ lässt sich jeder Wert der Anzeige einzeln ein- und ausschalten, ebenso beim jeweiligen Gerät:

| Wert | In der Anzeige | Anfangs |
| --- | --- | --- |
| Bandbreite | Graph oder Weltkugel, ↑ Upload, ↓ Download | an |
| Festplatte | Laufwerk-Icon, ↑ Lesen, ↓ Schreiben | aus |
| CPU | Prozessor-Icon, Prozent | an |
| RAM | Speicher-Icon, Prozent | an |
| GPU | Grafikkarten-Icon, Prozent | aus |
| VRAM | beim Grafikkarten-Icon, GB oder Prozent | aus |
| Temperatur von CPU und GPU | beim Icon des Geräts, Grad | aus |
| Temperatur des CPU Package (nur Windows) | beim Prozessor-Icon hinter der CPU-Temperatur, Grad | aus |
| Temperatur des RAM (nur Windows) | beim Speicher-Icon, Grad je Riegel | aus |
| Lüfter | Lüfter-Icon, Umdrehungen pro Minute | aus |
| Strom | Blitz oder Stecker, Watt | an |

Welche Lüfter die Anzeige zeigt, lässt sich beim Reiter „Kühlung“ mit dem Schalter rechts in jeder Zeile wählen. Ohne Auswahl sind es unter Windows die Pumpe und der CPU-Lüfter, auf dem Mac die ersten beiden Lüfter.

**Reihenfolge ändern:** Ein Segment in der Menü- oder Taskleiste mit der linken Maustaste an die gewünschte Stelle ziehen, zum Beispiel CPU ganz nach links, dann RAM, dann die Bandbreite. Während des Ziehens sind die anderen Segmente abgedunkelt. NetMet merkt sich die Reihenfolge, sie gilt in allen Designs und auch im Overlay. Die Reiter im Leistungsmonitor lassen sich genauso ziehen und ordnen auch die Anzeige um. „Reihenfolge zurücksetzen“ unter „System“ stellt die ursprüngliche wieder her. Was sich ein Segment teilt, bleibt beisammen, etwa CPU und RAM bei „Nur Text“.

Temperaturen werden ab 80 °C orange und ab 90 °C rot.

Neuere Werte sind anfangs aus, damit die Anzeige nach einem Update nicht plötzlich breiter wird. Der Leistungsmonitor zeigt trotzdem immer alle Werte, die NetMet auf dem Gerät messen kann.

Unter „Einheiten“ lassen sich alle Temperaturen zwischen Celsius und Fahrenheit umschalten und die Anzeige des Grafikspeichers zwischen GB und Prozent. Dort und über dem Diagramm lässt sich auch einstellen, wie oft gemessen wird, von zweimal pro Sekunde bis alle 10 Sekunden.

Ein anderer Zeitraum ist nach dem Umschalten sofort zu sehen. Ab 5 Minuten fasst das Diagramm Messungen zu Mittelwerten zusammen, bei 5 Minuten über 1 Sekunde, bei 60 Minuten über 12 Sekunden, bei 24 Stunden über knapp 5 Minuten und bei 7 Tagen über gut eine halbe Stunde. Kurze Spitzen fallen in der Kurve dort niedriger aus als bei 1 Minute. „Min“ und „Max“ über dem Diagramm kommen dagegen immer aus den einzelnen Messungen und können deshalb über oder unter der Kurve liegen.

### Verlauf der letzten 7 Tage

NetMet speichert den Verlauf der letzten 7 Tage auf dem Gerät, er bleibt also auch nach einem Neustart erhalten. Für jede Minute sind das der Mittelwert und bei den Kurven der großen Diagramme auch der kleinste und der größte Messwert, bei Paketen und Fehlern der Netzwerkadapter ihre Anzahl. Verschleiß und geschriebene Datenmenge der Laufwerke gehören nicht dazu. Die einzelnen Messungen der letzten 60 Minuten liegen nur im Arbeitsspeicher, nach einem Neustart hat der ältere Teil der Kurven deshalb nur einen Punkt pro Minute. Solange NetMet nicht läuft oder das Gerät schläft, misst es nichts, längere Pausen sind als Lücke in der Kurve zu sehen.

**Als CSV speichern:** Unter „System“ schreibt „Als CSV speichern …“ alle gespeicherten Minuten in eine Datei für Excel, Numbers oder andere Programme, mit einer Zeile pro Minute. Die Namen der Spalten stehen dort in der Sprache von NetMet. Steht im Gerät das Komma als Dezimalzeichen, trennt das Semikolon die Spalten, sonst das Komma. Temperaturen stehen dort immer in Celsius, Bandbreiten in Mbit/s.

Die Daten liegen als Textdateien, eine pro Tag, auf dem Mac unter `~/Library/Application Support/NetMet/History`, unter Windows unter `%LOCALAPPDATA%\NetMet\History`. NetMet überträgt sie nirgendwohin und löscht Dateien, die älter als 8 Tage sind. Wer einen Netzwerkadapter oder ein Laufwerk ab- oder anhakt, ändert damit nur die Werte ab diesem Moment; bei 24 Stunden und 7 Tagen bleiben die älteren mit der früheren Auswahl stehen.

Reicht auf dem Mac der Platz in der Menüleiste nicht, blendet macOS die Anzeige aus. Dann NetMet im Programme-Ordner noch einmal öffnen: Der Leistungsmonitor erscheint, und einzelne Werte lassen sich ausschalten.

### Aussehen

Unter „Aussehen“ stehen zehn Designs mit einer kleinen Vorschau zur Wahl, umschalten lässt sich jederzeit:

| Design | So sieht es aus |
| --- | --- |
| Verlaufskurven (Voreinstellung) | ein farbiges Feld pro Gerät, dahinter der Verlauf der letzten 60 Messungen |
| Ein Icon pro Gerät | schlicht, ohne Felder |
| Unterlinie | Auslastung als Balken unter den Werten, bei CPU und GPU ab 90 % rot |
| Segmentanzeige | Auslastung als Säule aus acht Segmenten |
| Icon im Ring | Auslastung als Ring um das Icon |
| Icon oben | Icon oder Graph oben, alle Werte in einer Zeile darunter |
| Glasleiste | eine gemeinsame Fläche mit Trennlinien, Auslastung als Linie am unteren Rand |
| Farbige Felder | ein farbiges Feld pro Gerät mit farbigen Icons |
| Ringe mit Zahl | Auslastung als Ring mit der Zahl darin |
| Nur Text | Beschriftungen wie „CPU“ und „RAM“ statt Icons, bei der Festplatte „L“ für Lesen und „S“ für Schreiben |

„Icon im Ring“ und „Glasleiste“ kürzen die Einheiten der Raten ab (Mbit statt Mbit/s), „Icon oben“ zeigt nur k, M oder G.

Dort gibt es auch sechs Sätze Icons: Linien mit SSD, Gefüllt, Zweifarbig, Lucide, Phosphor fein und Phosphor gefüllt.

Weitere Einstellungen unter „Aussehen“ und „Einheiten“:

- **Upload und Download:** getrennt oder zusammen als Summe, und die Einheit der Bandbreite: automatisch nach Auslastung in Bit oder Byte, oder fest kbit/s, Mbit/s, Gbit/s, kB/s, MB/s oder GB/s. Mbit/s, Gbit/s, MB/s und GB/s zeigen unter 10 zwei Nachkommastellen, wenn sie fest gewählt sind. Für die Festplatte gilt die Auswahl nicht.
- **Graph:** vier Arten für den Verlauf der Bandbreite, oder keiner. Verlaufskurven hat seine eigenen Kurven, dort ist die Auswahl ausgegraut.
- **Farbe:** Bei „Automatisch“ hat jedes Gerät seine eigene Farbe, die Glasleiste ist blau. Ein anderes Farbschema färbt auch die Icons, außer bei Verlaufskurven. Bei „Nur Text“ färbt es Zahlen und Graph.
- **Schrift, Schriftgröße und Schriftdicke:** Größere Schrift macht die Anzeige breiter. Dicken, die eine Schrift nicht hat, sind ausgegraut.

**Sprache:** NetMet gibt es auf Deutsch und auf Englisch. Anfangs richtet es sich nach dem System: Ist es auf Deutsch eingestellt, ist es auch NetMet, sonst erscheint alles auf Englisch. Unter „System“ lässt sich oben rechts fest „Deutsch“ oder „English“ wählen, das gilt sofort. Das Fenster für Updates folgt erst nach dem nächsten Start. Selbst vergebene Namen, etwa von Lüftern, bleiben unverändert, und Zahlen stehen weiter in der Schreibweise des Systems.

Auf dem Mac startet NetMet künftig bei der Anmeldung automatisch mit, sobald es aus dem Programme-Ordner geöffnet wurde, unter Windows nach der Installation mit der MSI. Abschalten lässt sich das unter „System“ mit „Bei Anmeldung starten“.

### Overlay

Unter „Overlay“ blendet „Immer im Vordergrund anzeigen“ die Anzeige ein zweites Mal ein: auf einer dunklen Fläche vor allen Fenstern, auch vor Videos und Programmen im Vollbild. Design, Farben und Schrift sind dieselben wie in der Menü- oder Taskleiste. Anfangs ist das Overlay aus.

- **Werte:** Unter „Werte im Overlay“ hat jeder Wert einen eigenen Schalter, unabhängig von der Menü- oder Taskleiste. Bis zur ersten Änderung dort zeigt das Overlay dieselben Werte wie sie, und „Wie in der Menüleiste“ oder „Wie in der Taskleiste“ rechts daneben stellt das wieder her. Welche Lüfter erscheinen und die Reihenfolge gelten für beide gemeinsam.
- **FPS (nur Windows):** Zeigt, wie viele Bilder pro Sekunde das Programm im Vordergrund zeichnet, zum Beispiel ein Spiel. Der Schalter erscheint, sobald der Dienst „NetMet Sensoren“ eingerichtet und aktuell ist, siehe [unten](#temperaturen-lüfter-und-fps-unter-windows). In der Taskleiste gibt es den Wert nicht. Ein Strich heißt, dass das Programm gerade nichts oder nur ab und zu etwas zeichnet. Auch bei Browsern steht oft ein Strich, weil bei ihnen ein anderer Prozess zeichnet als der, dem das Fenster gehört.
- **Transparenz:** Ein Schieberegler stellt sie von 0 bis 90 % ein, voreingestellt sind 30 %. Sie gilt für Fläche und Werte gemeinsam.
- **Position:** Anfangs oben in der Mitte des Hauptbildschirms. Mit der linken Maustaste lässt es sich verschieben, auch auf einen anderen Bildschirm; NetMet merkt sich die Stelle.
- **Leistungsmonitor:** Ein Rechtsklick auf das Overlay öffnet ihn, auch im Vollbild.
- **Tastenkombination:** Sie schaltet das Overlay ein und aus, in allen Programmen und auch im Vollbild. Anfangs ist keine festgelegt. Unter „Overlay“ auf „Tastenkombination festlegen …“ klicken, dann die gewünschten Tasten drücken und loslassen. Die Entf- oder die Löschtaste entfernt die Kombination, Esc bricht ab.

Funktionstasten gelten auch allein, alle anderen Tasten nur zusammen mit ⌘ oder ⌃ auf dem Mac und mit Strg oder Alt unter Windows. Unter Windows nicht möglich sind F12 und Kombinationen mit Strg+Alt, die wie AltGr ein Zeichen schreiben, zum Beispiel @. Eine festgelegte Kombination kommt bei anderen Programmen nicht mehr an.

Spiele im exklusiven Vollbild geben den Bildschirm unter Windows nicht frei, dort ist das Overlay nicht zu sehen. Im randlosen Fenstermodus erscheint es.

### Temperaturen, Lüfter und FPS unter Windows

Die Temperatur von CPU und RAM und die Drehzahl der Lüfter am Mainboard gibt Windows nur an einen Treiber heraus. NetMet bringt dafür einen eigenen Dienst mit, der erst auf Wunsch eingerichtet wird: im Leistungsmonitor beim Reiter „CPU“ oder „RAM“ auf „Temperaturen messen …“ klicken. Windows fragt einmal nach Administratorrechten. Derselbe Dienst zählt auch die FPS für das Overlay, denn die Ereignisse dafür zeigt Windows nur Administratoren und Diensten.

Die Dateien von NetMet tragen keine von Windows anerkannte Signatur, und ihr Ordner gehört dem angemeldeten Benutzer. Wer Administratorrechte erteilt, sollte dem Benutzerkonto also trauen, denn Schadsoftware dort könnte die Datei vorher austauschen.

Eingerichtet werden der Dienst „NetMet Sensoren“, der mit Systemrechten läuft, und der Open-Source-Treiber [PawnIO](https://github.com/namazso/PawnIO). Der Dienst schreibt Temperaturen und Drehzahlen alle zwei Sekunden in die Registry, NetMet liest sie dort nur. Bringt ein Update einen neueren Dienst mit, bietet der Leistungsmonitor dort an, ihn zu aktualisieren; auch das braucht Administratorrechte. Wer den Dienst schon vor der RAM-Temperatur, den Lüftern, den zwei CPU-Temperaturen oder den FPS eingerichtet hat, muss ihn dafür einmal aktualisieren. Er liest die Drehzahlen nur und steuert keine Lüfter. Das Netzwerk nutzt er nicht. Von anderen Programmen nimmt er nur eines an: das Zeichen, dass ein Overlay FPS zeigt.

Für die FPS hört der Dienst mit, was Windows selbst über neue Bilder meldet (Event Tracing for Windows), und schreibt jede Sekunde die Bildrate je Prozess in die Registry. Lesen kann sie dort jeder Benutzer des PCs. In Spiele greift NetMet nicht ein. Gezählt wird nur, solange ein Overlay die FPS zeigt.

Entfernen lässt sich beides mit einem weiteren Klick auf dieselbe Stelle oder in den Windows-Einstellungen unter „NetMet Sensoren“. Hat NetMet den Treiber dabei selbst installiert, fragt es, ob auch er weg soll, denn andere Messprogramme können ihn ebenfalls nutzen. Sonst lässt er sich in den Windows-Einstellungen unter „PawnIO“ entfernen.

Dieselben Fragen kommen, wenn NetMet deinstalliert wird. Bei `msiexec /quiet` fragt nur noch Windows nach Administratorrechten, und der Treiber bleibt. Ohne Administratorrechte bleibt auch der Dienst.

Auf Geräten mit Arm-Prozessor gibt es den Dienst nicht. Alle anderen Werte brauchen keine Administratorrechte.

### Unterschiede unter Windows

Die Anzeige sitzt in der Taskleiste, normalerweise links neben dem Infobereich mit der Uhr. Ein Klick mit der linken oder rechten Maustaste öffnet den Leistungsmonitor. Er erscheint auch, wenn NetMet noch einmal geöffnet wird.

- **Mehrere Bildschirme:** NetMet erscheint auf jedem Bildschirm, auf dem Windows eine Taskleiste zeigt, und zeigt überall dieselben Werte. Der Leistungsmonitor öffnet sich auf dem Bildschirm, auf dem geklickt wurde. Fehlt die Taskleiste auf den anderen Bildschirmen, lässt sie sich in den Windows-Einstellungen unter „Personalisierung“ > „Taskleiste“ > „Verhalten der Taskleiste“ einschalten.
- Windows 11 kann in der Taskleiste keinen Platz reservieren. Reicht er neben dem Infobereich nicht, weicht die Anzeige in eine freie Lücke weiter links aus. Ist die Taskleiste ganz voll, verdeckt sie Symbole.
- Neuere Windows-Versionen erlauben die Taskleiste am linken oder rechten Bildschirmrand. Dort zeigt NetMet nichts an.

## Updates

Veröffentlichte Versionen suchen täglich nach Updates und bieten sie zur Installation an ([Sparkle](https://sparkle-project.org)). Ein Punkt neben den Zahlen zeigt ein gefundenes Update an, installiert wird es im Leistungsmonitor unter „System“. Jedes Update und die Liste der Updates sind signiert; die App prüft beide Signaturen, die des Updates vor dem Entpacken, und lehnt andere ab, auch dann, wenn die Liste über längere Zeit keine gültige Signatur hat. Selbst gebaute Versionen haben keine Update-Funktion.

Unter Windows übernimmt das [WinSparkle](https://winsparkle.org), ebenfalls täglich und mit demselben Schlüssel signiert. Signiert ist dort nur die MSI, nicht die Liste der Updates. NetMet startet den Installer deshalb mit festen Optionen, übernimmt keine aus der Liste und gibt dem Download selbst einen Namen, damit ein Server ihn nicht in einen anderen Ordner lenken kann. Verweist die Liste statt auf eine MSI auf einen Link, öffnet es ihn nicht. Hinweise zu einem Update aus der Liste zeigt sein Fenster aber an, auch eine Webseite; die Listen von NetMet enthalten keine. Schlägt eine Suche fehl, etwa ohne Netz, wiederholt NetMet sie nach einer Stunde. Ein gefundenes Update meldet es in einem eigenen Fenster statt mit einem Punkt.

## Was gemessen wird

**Bandbreite:** Der Verkehr der angehakten Adapter: WLAN, Ethernet und USB-Tethering, auch im lokalen Netz. Die Einheit ist wählbar. Bei „Automatisch“ (kbit/s, Mbit/s oder Gbit/s, auf Wunsch kB/s, MB/s oder GB/s) richtet sie sich nach dem höchsten Wert der letzten 10 Sekunden, bei getrennter Anzeige für Upload und Download einzeln. VPN-Verkehr wird nicht doppelt gezählt.

**Qualität der Verbindung:** Die Werte kommen von den Adaptern selbst, NetMet schickt dafür nichts ins Netz.

- **Linkgeschwindigkeit:** Was Adapter und Gegenstelle ausgehandelt haben, nicht der tatsächliche Durchsatz. Bei WLAN ändert sie sich laufend; der Mac nennt dort nur die Senderate.
- **Paketverlust:** Der Anteil der Pakete im gewählten Zeitraum, die der Adapter oder das System verworfen hat, obwohl sie nicht beschädigt waren. Was unterwegs im Internet verloren geht, sieht ein Adapter nicht. Manche Treiber zählen hier auch Pakete mit, die nur aussortiert wurden.
- **Fehler:** Die Anzahl der Pakete im gewählten Zeitraum, die beschädigt ankamen oder sich nicht senden ließen.
- **Zählerstand:** Unter Paketverlust und Fehlern steht mit ↓ und ↑, was das System insgesamt gezählt hat, normalerweise seit dem letzten Start.
- **Signal (nur WLAN):** Die Empfangsstärke in dBm, auf dem Mac dazu das Rauschen. Je näher der Wert an 0 liegt, desto stärker ist das Signal. NetMet fragt dafür weder den Namen noch die Kennung des WLANs ab und braucht deshalb keinen Zugriff auf den Standort.
- **Wiederholt (nur WLAN unter Windows):** Der Anteil der gesendeten WLAN-Pakete, die mehr als einen Versuch brauchten. Ob das gezählt wird, hängt vom WLAN-Treiber ab. Ein Strich heißt, dass er nichts meldet; bleibt der Wert dauerhaft bei 0, zählt er die Wiederholungen womöglich nicht. Für macOS ist keine dokumentierte Schnittstelle bekannt, dort fehlt der Wert.

**CPU:** Die Auslastung aller Kerne zusammen, im Leistungsmonitor auf Wunsch auch die jedes einzelnen Kerns. Die Kerne stehen dort in der Reihenfolge, in der macOS sie meldet.

**RAM:** Belegter Speicher wie in der Aktivitätsanzeige, also ohne Dateicache.

**Festplatte:** Was die angehakten Laufwerke zusammen gerade lesen und schreiben, auch externe. Beim Reiter „Festplatte“ steht jedes mit seinen Volumes, zum Beispiel „Samsung PSSD T7 (Backup)“. NetMet merkt sich die Auswahl anhand der Seriennummer. Meldet ein externes Laufwerk keine eigene, gilt sie nur für denselben Anschluss. Die Einheit (kB/s, MB/s oder GB/s) richtet sich wie bei der automatischen Einheit der Bandbreite nach dem höchsten Wert der letzten 10 Sekunden. Eingebundene Disk-Images zählen nicht doppelt.

**Zustand der SSD:** Temperatur, Verschleiß und geschriebene Datenmenge meldet jede NVMe-SSD selbst. 100 % Verschleiß heißt: Die vom Hersteller erwartete Lebensdauer ist aufgebraucht, kaputt ist sie damit nicht. Die Temperatur liest NetMet alle 5 Sekunden, im Akkubetrieb nur bei geöffnetem Leistungsmonitor. Andere Laufwerke, etwa per SATA oder die meisten per USB, zeigen einen Strich.

**GPU:** Die Auslastung, die der Grafiktreiber meldet.

**VRAM:** Macs mit Apple Silicon haben keinen eigenen Grafikspeicher. NetMet zeigt deshalb, wie viel vom gemeinsamen Speicher die GPU gerade belegt.

**Temperatur:** Der Durchschnitt der Sensoren in den CPU-Kernen und in der GPU. Einen eigenen Wert für das CPU Package gibt es nur unter Windows. Eine RAM-Temperatur gibt es auf dem Mac nicht: Der Speicher ist fest auf dem Chipgehäuse verlötet, Riegel gibt es keine, und ein dokumentierter Sensor ist nicht bekannt.

**Lüfter:** Die Drehzahl jedes eingebauten Lüfters. Auf Macs ohne Lüfter, etwa dem MacBook Air, fehlt der Reiter „Kühlung“.

**Strom:** Der Blitz zeigt, was der ganze Mac gerade verbraucht. Der Stecker erscheint, sobald ein Netzteil angeschlossen ist, und zeigt, wie viel Watt über das Kabel ankommen. Davon versorgt ein Teil den Mac, der Rest lädt den Akku; diese Ladeleistung steht beim Reiter „Strom“.

**Akku:** „Restlaufzeit“ und beim Laden „Voll in“ sind die Schätzungen von macOS. Nach dem Ein- oder Ausstecken rechnet es erst neu, so lange steht dort ein Strich. „Zustand“ ist die maximale Kapazität im Vergleich zum neuen Akku. Sie und die Ladezyklen kommen aus dem Systembericht von macOS (`system_profiler`), den NetMet stündlich im Hintergrund abfragt.

Temperaturen, Drehzahlen, der Zustand der SSD, GPU-Werte und Watt kommen aus Schnittstellen, die Apple nicht dokumentiert. Meldet ein Mac einen Wert nicht, steht in der Anzeige ein Strich.

Unter Windows gilt abweichend:

- **CPU:** Die Auslastung aller Kerne nach `GetSystemTimes`, bei mehreren Prozessorgruppen (mehr als 64 logische Prozessoren) über alle Gruppen summiert. Der Task-Manager kann andere Werte zeigen. Bearbeitet ein Kern zwei Threads zugleich (Hyper-Threading, SMT), steht bei „Kerne“ wie im Task-Manager jeder logische Prozessor für sich, beschriftet mit „Thread“ statt „Kern“.
- **RAM:** „In Verwendung“ wie im Task-Manager.
- **Festplatte:** Alle eingebauten und angeschlossenen Laufwerke, im Leistungsmonitor mit ihren Laufwerksbuchstaben. Ein Speicherplatz steht dort als ein Laufwerk. Eingebundene Images stehen dort nicht, denn sie liegen auf anderen Laufwerken. Die Auswahl gilt, solange Windows das Laufwerk als dasselbe Gerät erkennt; an einem anderen Anschluss kann es als neues zählen. Zählt Windows nicht mit, ist der Wert ausgeblendet.
- **Zustand der Festplatten:** Temperatur, Verschleiß und geschriebene Datenmenge meldet jedes Laufwerk selbst, ohne den Dienst „NetMet Sensoren“ und ohne Administratorrechte. 100 % Verschleiß heißt: Die vom Hersteller erwartete Lebensdauer ist aufgebraucht, kaputt ist die SSD damit nicht. NVMe-SSDs kennen alle drei Werte. SATA-SSDs melden nur, was sie in ihrer Statistik führen. Von Festplatten mit drehenden Scheiben liest NetMet einmal pro Stunde nur die geschriebene Datenmenge, damit sie weiter schlafen können. Laufwerke per USB und in Speicherplätzen zeigen einen Strich, ebenso jeder Wert, den ein Laufwerk nicht meldet. Die Temperatur liest NetMet alle 5 Sekunden, im Akkubetrieb nur bei geöffnetem Leistungsmonitor.
- **GPU:** Die Auslastung des am stärksten beschäftigten Teils der Grafikkarte.
- **VRAM:** Der belegte Speicher der Grafikkarte. Hat sie weniger als 1 GB eigenen, wie bei Grafik im Prozessor, zählt der gemeinsam genutzte Speicher mit.
- **GPU-Temperatur:** Kommt vom Grafiktreiber. Meldet er keine, ist der Wert ausgeblendet.
- **Temperatur von CPU und CPU Package:** Kommen vom Dienst „NetMet Sensoren“ und sind ohne ihn ausgeblendet. „CPU“ ist der Durchschnitt der Kerne: bei Intel „Core Average“, bei AMD Ryzen die Temperatur der Chiplets mit den Kernen (CCD, Tdie). „CPU Package“ ist der Wert für den ganzen Prozessor: bei Intel „CPU Package“, bei AMD Ryzen „Tctl/Tdie“. Das Package ist meist wärmer. Andere Programme und das BIOS können unter „CPU“ einen anderen Sensor meinen. Meldet der Prozessor nur eine Temperatur, zeigt NetMet nur diese, ohne Umschalter. In der Taskleiste steht sie bei „Nur Text“ hinter „CPU“ und das Package hinter „PKG“.
- **RAM-Temperatur:** Kommt ebenfalls vom Dienst „NetMet Sensoren“, mit einem Wert je verbautem Riegel. Im Leistungsmonitor stehen die Werte beim Reiter „RAM“ in der Spalte „Temperatur“ als „Riegel 1“, „Riegel 2“ und so weiter, und das Diagramm zeigt für bis zu acht Riegel je eine gepunktete Linie in einer eigenen Farbe, ab dem fünften wiederholen sich die Farben. Die Skala rechts steht dann in Grad statt in GB. Der Reiter „Kühlung“ zeigt dieselben Werte als „RAM 1“, „RAM 2“ und so weiter. Die Nummern folgen der Reihenfolge, in der sich die Riegel melden, und müssen nicht zur Beschriftung auf dem Mainboard passen. Hat ein Riegel keinen Temperatursensor, was bei DDR4 häufig ist, steht dort ein Strich. Findet der Dienst keinen Riegel, etwa bei fest verlötetem Speicher in Notebooks, ist der Wert ausgeblendet.
- **FPS:** Gezählt wird, was ein Programm über Direct3D ausgibt. Bei Programmen ohne Direct3D, etwa mit Vulkan oder OpenGL, zählt NetMet die Bilder, die der Grafikkern von Windows annimmt. Der Wert gilt für die letzte Sekunde und kommt ein bis zwei Sekunden verzögert an.
- **Lüfter und Pumpe:** Was an den Lüfteranschlüssen des Mainboards steckt, liest der Dienst „NetMet Sensoren“, auch die Pumpe einer Wasserkühlung, deren Tachokabel dort angeschlossen ist. Über USB fragt NetMet keine Geräte ab. Ein Anschluss erscheint, sobald sich dort etwas gedreht hat. Die Namen richten sich nach dem Modell des Mainboards, zum Beispiel „CPU-Lüfter“ oder „AIO-Pumpe“. Ist das Modell nicht bekannt, sind die Anschlüsse nur nummeriert. Welcher Lüfter wirklich an einem Anschluss steckt, kann NetMet nicht erkennen. Den Lüfter der Grafikkarte meldet der Grafiktreiber, auch ohne den Dienst. Meldet er keinen, fehlt der Lüfter.
- **Mehrere Grafikkarten:** In der Taskleiste steht die mit dem meisten eigenen Speicher, im Leistungsmonitor lassen sich alle auswählen.
- **Strom:** Nur auf Geräten mit Akku. Im Akkubetrieb steht dort der Verbrauch des ganzen Geräts, am Netzteil die Ladeleistung. Den Verbrauch am Netzteil misst NetMet unter Windows nicht. Ohne Akku ist der Wert ausgeblendet.
- **Akku:** Die „Restlaufzeit“ schätzt Windows, und nur im Akkubetrieb. Wie lange das Laden noch dauert, meldet Windows nicht. „Zustand“ ist die heutige volle Kapazität geteilt durch die ursprüngliche, höchstens 100 %. Die Ladezyklen zählt der Akku selbst; tut er das nicht, steht dort ein Strich. Bei zwei Akkus gilt der Zustand für beide zusammen, und es zählt der mit den meisten Ladezyklen.

## Architektur

[![Architektur von NetMet](docs/architecture.drawio.svg)](docs/architecture.drawio.svg)

Oben steht die macOS-App, in der Mitte Bau und Auslieferung über GitHub, unten die Windows-App mit dem Dienst für Temperaturen, Lüfter und FPS.

Das Bild lässt sich in [draw.io](https://app.diagrams.net) öffnen und bearbeiten. Es wird bei jeder Änderung am Aufbau mit aktualisiert: `docs/architecture.drawio` ändern, dann mit `docs/render.mjs` neu zeichnen (braucht `mxgraph@4.2.2` und Playwright).

## Selbst bauen

### macOS

Eine laufende Version vorher beenden. Benötigt die Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
rm -rf /Applications/NetMet.app
ditto dist/NetMet.app /Applications/NetMet.app
open /Applications/NetMet.app
```

### Windows

Gebaut wird unter Ubuntu, auch in WSL. Benötigt [Rust](https://rustup.rs) und das [.NET SDK](https://dotnet.microsoft.com/download) ab Version 8.

```sh
sudo apt install build-essential unzip gcc-mingw-w64-x86-64 wixl msitools
rustup target add x86_64-pc-windows-gnu
NETMET_UPDATE_KEY='' windows/package.sh 0.0.0
```

Die MSI liegt danach unter `dist/windows/NetMet.msi`.

### Texte

Im Code stehen alle Texte auf Deutsch. Die englischen stehen für beide Systeme in `Sources/NetMetCore/English.txt`, eine Zeile je Text. Fehlt dort einer, schlagen die Tests auf beiden Systemen fehl.

## Neue Version veröffentlichen

Einmalig einrichten:

1. Schlüssel erzeugen: `openssl rand -base64 32`
2. Als Repository-Secret `SPARKLE_PRIVATE_KEY` bei GitHub speichern und zusätzlich sicher aufbewahren. Geht der Schlüssel verloren oder ändert er sich, nehmen installierte Apps keine Updates mehr an.

**Automatisch:** Der Workflow „Daily“ ist täglich für 3:17 Uhr UTC geplant, GitHub startet ihn oft erst Stunden später. Hat sich die App seit dem letzten Release geändert und sind Sicherheitsprüfung und alle Tests grün, veröffentlicht er `main` als neue Version und erhöht dabei die letzte Stelle der Nummer. Ist etwas rot, erscheint nichts.

**Von Hand:** Für einen größeren Versionssprung bei GitHub unter Actions den Workflow „Release“ auf `main` starten und eine höhere Versionsnummer eingeben, zum Beispiel `1.3.0`.

Beide Wege bauen die Apps für macOS und Windows mit DMG und MSI, signieren die Updates, prüfen die Signaturen und veröffentlichen alles unter derselben Versionsnummer in einem Release.

## Sicherheitsprüfung

Der Workflow „Security“ läuft täglich, bei jedem Pull Request und vor jedem Release, nur mit Open-Source-Werkzeugen:

- [OSV-Scanner](https://github.com/google/osv-scanner): bekannte Schwachstellen in den Abhängigkeiten (Swift, Rust und .NET). WinSparkle und PawnIO kennt er nicht.
- [Gitleaks](https://github.com/gitleaks/gitleaks): Schlüssel und Passwörter in der Git-Historie samt Merges, auch private Update-Schlüssel
- [zizmor](https://github.com/zizmorcore/zizmor): unsichere Einstellungen in den Workflows
- [Clang Static Analyzer](https://clang-analyzer.llvm.org) und AddressSanitizer: Speicherfehler im Code der Mac-App. Die C-Programme für Windows prüft der Analyzer von GCC im Workflow „Windows“.

Ergebnisse stehen bei GitHub unter Actions. In öffentlichen Repositories schaltet GitHub zeitgesteuerte Workflows nach 60 Tagen ohne Aktivität ab; dann unter Actions den Workflow „Daily“ wieder einschalten.

## Lizenz

Copyright © 2026 Rene Leitner. NetMet ist Open Source unter der [GNU General Public License, Version 3](LICENSE): Jeder darf es nutzen, ändern und weitergeben. Wer eine geänderte Version weitergibt, muss ihren Quellcode unter derselben Lizenz mitliefern.

Für Updates nutzt NetMet [Sparkle](https://github.com/sparkle-project/Sparkle), ebenfalls Open Source ([Lizenz](https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE)). Beide Lizenztexte liegen der App bei.

Die Windows-Version nutzt [WinSparkle](https://github.com/vslavik/winsparkle) (MIT) und [windows-rs](https://github.com/microsoft/windows-rs) (MIT oder Apache 2.0). Der Dienst für Temperaturen und Lüfter nutzt [LibreHardwareMonitorLib](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) (MPL 2.0) und den Treiber [PawnIO](https://github.com/namazso/PawnIO) (GPL 2 oder neuer), dessen Installationsprogramm NetMet als eigene Datei unverändert mitliefert. Der Treiber ist Open Source. Zum Installationsprogramm liegt in [seinem Repository](https://github.com/namazso/PawnIO.Setup) kein Quellcode, weitergeben darf man es unverändert. Die Lizenzhinweise liegen der MSI bei.

Die Icons stammen von [Lucide](https://github.com/lucide-icons/lucide) (ISC), [Tabler Icons](https://github.com/tabler/tabler-icons) (MIT), [Phosphor](https://github.com/phosphor-icons/core) (MIT) und [Material Symbols](https://github.com/google/material-design-icons) (Apache 2.0). Die Pfeile, die SSD und die Gerätesymbole der Sätze „Gefüllt“ und „Zweifarbig“ sind selbst gezeichnet. Die Lizenztexte liegen beiden Apps bei.

Die MSI entsteht mit [msitools](https://gitlab.gnome.org/GNOME/msitools) (LGPL 2.1 oder neuer).
