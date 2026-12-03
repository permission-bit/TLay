# Terminal Layout · macOS

Automatische Fensterlayouts für Terminal, iTerm2 und weitere macOS-Apps – direkt aus der Menüleiste.

Native SwiftUI-App für macOS 13 oder neuer. Englisch ist die Standardsprache.
Die App enthält alle benötigten Ressourcen und benötigt weder Rust noch einen Account.

## Schnellstart

Voraussetzungen: macOS 13+ und Xcode Command Line Tools (`xcode-select --install`).
Nach dem Klonen des Repositorys im Projektordner ausführen:

```bash
bash build-app.sh
open "Terminal Layout.app"
```

Danach unter **Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen**
Terminal Layout freigeben. Für das Öffnen neuer Terminals kann zusätzlich eine
Automation-Freigabe erforderlich sein.

Das Repository enthält den Quellcode. Die App wird lokal gebaut; generierte Apps,
Build-Verzeichnisse und lokale Entwicklungsumgebungen werden nicht versioniert.

## Starten und bauen

Nach dem Build die **Terminal Layout.app** im Finder doppelklicken.

    bash build-app.sh
    open "Terminal Layout.app"

Der Build enthält Apple Silicon und Intel. Für einen schnelleren lokalen Build:

    ARCHITECTURES=arm64 bash build-app.sh

Die Xcode Command Line Tools werden benötigt. Alternativ das Projekt
**TerminalLayout.xcodeproj** in Xcode öffnen und das Scheme **TerminalLayout** starten.

## Bedienung

Beim ersten Start erscheint die Sprachauswahl. Verfügbar sind Englisch, Deutsch, Spanisch,
Französisch, Italienisch, Portugiesisch (Brasilien), Russisch, Hindi, Arabisch,
Chinesisch (vereinfacht), Japanisch und Koreanisch. Die Sprache lässt sich jederzeit oben
über das Globus-Menü ändern. Arabisch verwendet die Schreibrichtung von rechts nach links.

Die App speichert Sprache, App-Auswahl, Fensterabstand und Layout automatisch.
Drei Layouts stehen zur Wahl: vier Viertel, nebeneinander und ein großes Fenster.
Ab Version 0.3 läuft sie als **Menüleisten-App im Hintergrund** weiter, auch wenn du das
Einstellungsfenster schließt. Das Vier-Viertel-Symbol oben in der macOS-Menüleiste öffnet
Einstellungen, Pause-Schalter, „Jetzt anordnen“ und die Ordnerübersicht. Beenden geht über
„Terminal Layout beenden“ in diesem Menü.

Ab Version 0.4 gibt es dort **„4 neue Terminals öffnen“** und **„2 neue Terminals öffnen“**.
Sie öffnen Apple Terminal im 2×2-Raster beziehungsweise nebeneinander auf dem Bildschirm
mit dem Mauszeiger. Dock und Menüleiste bleiben frei. Die neuen Fenster bekommen größere
Schrift entsprechend der Einstellung (abschaltbar), kommen nach vorne und das erste Fenster
ist zum Schreiben aktiv. Der kurze linke zsh-Prompt wird vor dem Öffnen eingerichtet.
Die Auswahl stellt auch das laufende Layout auf vier Viertel beziehungsweise zwei Spalten um.
Die neuen Fenster haben bei der automatischen Anordnung Vorrang vor bereits offenen Fenstern.
Die Aktion funktioniert auch bei pausierter Automatik. macOS kann einmalig die Automation
von Terminal erlauben lassen; Fehler erscheinen im Menü und im Einstellungsfenster.

Bei „Four quarters“ ist für zwei neue Terminals der Modus **„2 Terminals oben · Browser unten“**
vorausgewählt: zwei Viertel oben, Browser über die gesamte untere Hälfte. Alternativ gibt es
**„2 Terminals links · Browser rechts“**: zwei Viertel links übereinander, Browser über die rechte Hälfte.
Zusätzlich gibt es **„2 Terminals links · GitHub rechts“**: gleicher Aufbau, aber der Browser
öffnet das GitHub-Repository des gewählten Arbeitsordners in einem neuen Tab. Vorhandene Tabs
bleiben erhalten. Die App erkennt SSH-/HTTPS-Remotes auch aus Unterordnern und bevorzugt
`origin`, danach andere GitHub-Remotes. Ohne passenden Remote bleibt es beim normalen
Browserlayout. Die bisherigen Browser- und VS-Code-Modi bleiben separat auswählbar.
**„Projekt-Schreibtisch“** ergänzt ein Viererlayout: ein Terminal oben links, GitHub im
Browser oben rechts, VS Code unten links und Finder unten rechts. Terminal, Editor und
Finder öffnen denselben gewählten Ordner; ohne GitHub-Remote bleibt es beim Browser.
Finder wird wie mit `open .` über Launch Services geöffnet. Fehlt eine Begleit-App oder
deren Freigabe, startet der Rest und die Oberfläche zeigt den unvollständigen Start an.
Die Ordnerauswahl in der Menüleiste unterstützt dafür auch ein einzelnes Terminal.

Die Oberfläche begrenzt die Inhaltsbreite, passt die Layoutauswahl an die Fenstergröße an
und zeigt die Auswahl zusätzlich mit einem Häkchen. Projektpfade haben eine sichtbare
Beschriftung und Validierung; Hell-/Dunkelmodus und RTL verwenden die Systemdarstellung.
„Arbeitsbereich öffnen“: ⌘⇧↩; „Fenster anordnen“ in der Kopfleiste: ⌘↩.

**„2 Terminals links · VS Code rechts“** öffnet stattdessen ein neues VS-Code-Fenster rechts
mit genau dem Arbeitsordner der beiden Terminals. Der Modus ist in der Haupt-GUI und im
Menü auswählbar. Andere VS-Code-Fenster werden nicht für dieses Projekt umgenutzt.
Die genaue Platzierung von VS Code benötigt die macOS-Bedienungshilfen-Freigabe; ohne sie
öffnen sich Ordner und Terminals trotzdem. Die App fordert die fehlende Freigabe direkt an
und holt die Anordnung nach deren Aktivierung automatisch einmalig nach, auch bei pausierter
Automatik. Echten macOS-Vollbildmodus beendet sie vor dem Einpassen der VS-Code-Fenster.
Eine bereits links gestapelte Terminal-Paarung wird nach einem App-Neustart wiedererkannt.
Beide Modi lassen sich im Hauptfenster mit einer Layoutvorschau und im Menüleisten-Popup auswählen.
Ein bereits geöffneter Browser wird verwendet (bevorzugt der Standardbrowser), andernfalls
öffnet die App den Standardbrowser. Safari und Chromium-Browser benötigen dafür gegebenenfalls
eine zusätzliche Automation-Freigabe; andere Browser werden über Bedienungshilfen angeordnet.
„Nur Terminals“ schaltet die Browser-Ergänzung aus. Vier neue Terminals behalten das 2×2-Raster.
Die automatische Anordnung berücksichtigt die beiden Browser-Modi ebenfalls, wenn zwei Terminals
und ein Browser auf demselben Bildschirm verfügbar sind.

Die Menüleiste verwendet wieder ein natives macOS-Menü mit dem systemeigenen Material.
„2/4 neue Terminals“ öffnet ein Untermenü. Ein Klick auf „Ordner eingeben …“ aktiviert die
Eingabe direkt an der angeklickten Menüposition im gleichen Glas-Stil, ohne Titelleiste und
ohne ein zusätzliches Fenster in der Bildschirmmitte. Die Systemmenü-Verfolgung endet vor
der Texteingabe, damit die Tastatur normal bedienbar bleibt.
Beim Tippen werden passende Unterordner vorgeschlagen. Ein Klick oder Tab vervollständigt
den Pfad; sobald ein vollständiger existierender Ordner eingegeben ist, verschwindet die
Vorschlagsliste. Enter oder „Terminals starten“ bestätigt die Auswahl. Ein bloßer
Fokuswechsel öffnet keine Terminals und schließt das Eingabefenster nicht.
`TerminalLayout` wird z. B. zu `/Users/rastafari/TerminalLayout`; auch `~/dev/cam` und
absolute Pfade sind möglich. Der aufgelöste Pfad erscheint unter der Eingabe. Erst
„Terminals starten“ öffnet die Fenster. „Finder-Ansicht auswählen …“ öffnet auf Wunsch
den klassischen Ordnerdialog und startet nach der Bestätigung; standardmäßig erscheint dieser nicht.
Alle neuen Fenster wechseln in den gewählten Ordner und aktivieren eine vorhandene
`.venv`, `venv`, `env`, `.env` oder eine andere direkt darin liegende Umgebung mit `bin/activate`.
Nach dem Einrichten werden Login-Text, Startbefehle und die anfängliche Bildschirmausgabe aus
dem neuen Fenster entfernt. Sichtbar bleibt eine rote Prompt-Zeile: links `❯`, rechts nur
der aktuelle Ordnername, ohne Benutzer-/Rechnerangabe. Auch im Benutzerordner steht dessen
Name statt `~`. Lange Ordnernamen werden bei Platzmangel
abgekürzt. Die venv bleibt aktiv, ohne einen zusätzlichen `(venv)`-Präfix einzublenden.
Neue Terminals erhalten einen fast schwarzen Hintergrund mit leichtem Rotstich, warme rote
Schrift, einen roten Cursor und Menlo. Die Farben gelten nur für diese Tabs; gespeicherte
Standardprofile bleiben unverändert. Programm-Ausgaben dürfen weiterhin eigene ANSI-Farben verwenden.
Innerhalb von drei Sekunden schließt Escape die zuletzt erzeugte Fenstergruppe wieder.
Die genaue Frist wird unabhängig von der Anzeige geprüft. Während Menüs und Dialoge offen sind,
werden keine Fensteraktionen ausgeführt. Die Escape-Erkennung ist nur während dieser drei
Sekunden angemeldet; in anderen Apps werden keine Tastendrücke abgefangen. Ohne Bedienungshilfen geht der Terminalstart
über Automation weiterhin, Escape dann über die App oder den Rückgängig-Menüpunkt.

Nach dem Stabilitäts-Update startet eine bestehende Installation einmalig mit pausierter
Automatik; deine übrigen Einstellungen bleiben erhalten. Die Automatik kann anschließend
explizit wieder aktiviert werden. Menüaktionen warten auf das Ende des Menüs, Ordnerdialoge
arbeiten ohne blockierende modale Schleife, und verzögerte Ergebnisse älterer Anordnungen
überschreiben keinen neu gestarteten Vorgang.

Der isolierte Menütest prüft zehn echte „Enter folder“-Menüaktionen abwechselnd für 2 und 4
Terminals, die Ordner-Vorschläge, ihre Vervollständigung und ihr Ausblenden sowie Enter.
Er prüft genau einen Startaufruf pro Bestätigung, öffnet dabei aber keine Terminals oder Browser:

    perl -e 'alarm 12; exec @ARGV or die $!' "Terminal Layout.app/Contents/MacOS/TerminalLayout" --test-menu

`build-app.sh` verwendet automatisch ein gültiges Apple-Development-/Developer-ID-Zertifikat
im Schlüsselbund; alternativ `SIGNING_IDENTITY` explizit setzen. Die Signieridentität muss
zwischen Neubauten gleich bleiben. Ein Ad-hoc-Build ist nur mit `SIGNING_IDENTITY=-`
ausdrücklich möglich und kann erneute macOS-Freigaben verlangen.

Optionaler echter Terminaltest (öffnet und schließt eigene 2/4 Testfenster):

    "Terminal Layout.app/Contents/MacOS/TerminalLayout" --test-terminals

Er prüft den Arbeitsordner mit Leerzeichen/Apostroph sowie die Aktivierung in jeder Shell.
macOS muss die Automation der signierten App vorher erlauben. Ein eigener Browser-Test prüft
beide Positionen mit jeweils einem neuen, anschließend geschlossenen Safari-Testfenster:

    "Terminal Layout.app/Contents/MacOS/TerminalLayout" --test-browser-layouts

Die Tests aus `test-app.sh` öffnen keine Fenster.

Nach einem Neubau: Terminal Layout über sein Menü beenden und die **Terminal Layout.app**
aus diesem Projektordner neu öffnen. Eine eventuell verwendete Kopie in „Programme“ ebenfalls
ersetzen. Falls macOS die Fenstersteuerung blockiert, die Bedienungshilfen-Freigabe für diese
App unter Datenschutz & Sicherheit aus- und wieder einschalten.

Wenn „Open Settings“ trotz aktivierter Freigabe immer wieder erscheint, kann nach dem
lokalen Ad-hoc-Neubau ein alter Berechtigungseintrag übrig sein. Terminal Layout vollständig
beenden, unter Datenschutz & Sicherheit → Bedienungshilfen den Eintrag „Terminal Layout“
mit **− entfernen** und mit **+ die neu gebaute App aus diesem Projektordner** hinzufügen.
Den Schalter aktivieren und genau diese App neu starten. Nur das Einstellungsfenster zu
schließen beendet die Hintergrund-App nicht. Die App muss dafür nicht erneut gebaut werden.

**Standard: Automatik an, vier Viertel, viermal ⌘+.** Öffne nach der Einrichtung ein neues
Terminalfenster: Es erhält automatisch ein Viertel seines Bildschirms, auch wenn erst ein
Fenster offen ist. Weitere Fenster belegen die nächsten Plätze. Die App erkennt Änderungen
etwa jede Sekunde und wartet bei gerade entstehenden Fenstern kurz nach.
Manuelles Verschieben wird bis zur nächsten Änderung an der Fensteranzahl oder am Layout
respektiert. Der Automatik-Schalter pausiert Anordnung und Schriftvergrößerung.

„Fenster anordnen“ oder ⌘↵ wendet das Layout einmalig an, auch im pausierten Modus.
Dock und Menüleiste bleiben frei. Zusätzliche Fenster
bleiben an ihrem Platz; minimierte Fenster und Vollbildfenster werden übersprungen.
Die Fensterverwaltung verwendet direkt die öffentliche macOS-Accessibility-Schnittstelle.

Erlaube **Terminal Layout** einmalig unter Systemeinstellungen → Datenschutz & Sicherheit →
Bedienungshilfen. Bei Rückkehr zur App wird die Berechtigung erneut geprüft.
Nach einem lokalen Neubau kann die Freigabe erneut nötig sein.

## Schrift, Hintergrundstart und Ordner

Die Schriftvergrößerung führt den **eigenen Befehl des Terminals für größere Schrift** aus.
Standardmäßig vier Schritte, einstellbar von null bis zwanzig. Sie erfolgt erst, wenn das betreffende
Terminalfenster aktiv ist. Die App gibt dafür keine globalen Tastendrücke an andere Apps weiter.
Erfolgreiche Schritte werden pro Fenster lokal gespeichert, damit sie nach einem App-Neustart
nicht nochmals ausgeführt werden. Die Einstellung wirkt auf Terminal und iTerm2; andere
ausgewählte Apps werden nur angeordnet.

„Bei der Anmeldung öffnen“ verwendet SMAppService und ist standardmäßig aus.
Es wird nur durch deine Auswahl eingeschaltet. macOS kann eine Freigabe verlangen.
Ein lokaler Ad-hoc-Build ist noch kein signierter und notarisierter öffentlicher Release.

**„Terminals nach Arbeitsordner gruppieren“** sortiert die Fenster im normalen Layout nach
ihrem vollständigen lokalen Pfad und zeigt eine eigene, anklickbare Ordnerübersicht.
Die aktive Registerkarte wird berücksichtigt. Unbekannte Ordner bleiben als unbekannt sichtbar.
Lokale Shell-Pfade werden über die Terminal-Metadaten und öffentliche Prozess-APIs ermittelt;
es werden weder Terminalpuffer noch Befehlsverläufe gelesen. Gegebenenfalls fragt macOS
nach Zugriff auf Terminal/iTerm2 unter Datenschutz & Sicherheit → Automation.
Diese Erkennung läuft getrennt von der Anordnung, sodass ein Freigabedialog sie nicht aufhält.
Entfernte SSH-Pfade werden nicht ermittelt.

**F3 / Mission Control bleibt macOS vorbehalten.** macOS bietet Gruppierung nach Anwendung.
Diese App kann dort keine eigenen Pfadgruppen anlegen. „F3-Einstellungen“ öffnet die passenden
Systemeinstellungen; Pfadgruppen und gezieltes Fensterwechseln bietet die eigene Ordnerübersicht.
Siehe [Apple: Mission Control](https://support.apple.com/en-gb/guide/mac-help/mh35798/mac).

## Prompt und Zurücksetzen

„Prompt installieren“ richtet den kurzen zsh-Prompt ein: Eingabe links hinter ❯,
nur der aktuelle Ordnername rechts, beides in Rot. Änderungen gelten in neuen Terminalfenstern.
Zsh-Konfigurationen mit exportiertem ZDOTDIR werden berücksichtigt.

**„Auf Werkseinstellungen zurücksetzen“** öffnet einen Bestätigungsdialog. Danach gelten
Englisch, erneute Sprachauswahl, Terminal und iTerm2, automatische vier Viertel, 12 pt Abstand
und vier Schriftvergrößerungen für neue Fenster. Ordnergruppierung und Anmeldestart werden
ausgeschaltet. Bestehende Fenster werden nicht kleiner geschrieben.
Der von uns installierte Prompt wird entfernt, auch die bekannten früheren CLI-Versionen.
Eigene Shell-Einstellungen und später ergänzte Inhalte bleiben erhalten.
Vor jeder Shell-Änderung wird eine private Sicherung angelegt. Fehlerhafte Prompt-Markierungen
brechen den Vorgang ab.

Die App setzt keine fremden Apps oder macOS-Berechtigungen zurück und löscht keine Sicherungen.
Fensterpositionen lassen sich separat über **„Positionen wiederherstellen“** zurückholen,
solange die App läuft und die Fenster noch existieren.
Dabei wird die Automatik pausiert.

Einstellungen und Shell-Sicherungen liegen unter
~/Library/Application Support/com.rastafari.terminallayout/.
Es gibt keine Telemetrie oder Netzwerkverbindungen.

Das lokale Journal window-zoom.json merkt sich ausgeführte Schriftvergrößerungen.
Es enthält Fensterkennungen und Schrittzahlen, keine Terminal-Inhalte.

## Prüfen

    bash test-app.sh

Prüft sicheren Prompt-Einbau/-Ausbau, alte Versionen, Symlinks, Dateirechte, Sicherungen,
Werkseinstellungen, Sprachpersistenz, Erststart, Fehlerbehandlung, Layout-Geometrie und
Vollständigkeit aller zwölf Übersetzungen. Tests verwenden ausschließlich temporäre Dateien.
Zusätzlich wird die Automatik mit einem simulierten Fensterzugriff geprüft: neue/geschlossene
Fenster, vier Schriftvergrößerungen, Pause, Wiederaufnahme, Neustart, fehlgeschlagene Aktionen,
begrenzte Wiederholungen, Pfadgruppen, Abbruch laufender Vorgänge und mehrere Bildschirme.
Das tatsächliche Verschieben fremder Fenster muss zusätzlich auf einem Mac mit erteilter
Berechtigung geprüft werden.

Die signierte App bietet außerdem `--test-menu`, `--test-terminals` und
`--test-browser-layouts` für isolierte Live-Prüfungen. Vorher die laufende App beenden.
Der VS-Code-Test startet ausdrücklich als GUI, damit dessen macOS-Freigabe gilt:

    open -n "Terminal Layout.app" --args --test-code-workspace

Er prüft einen eigenen leeren Projektordner, die rechte Fensterposition nach dem Laden
und unveränderte vorhandene Editorfenster; anschließend schließt er sein Testfenster und
beendet sich. Ergebnis: `~/Library/Application Support/com.rastafari.terminallayout/code-launch-test.json`.
Danach die App normal starten. `--check-window-access` prüft den Bericht der laufenden GUI;
eine direkt gestartete CLI kann eine andere macOS-Freigabe haben.

## Veröffentlichung

Ein Xcode-Projekt und ein universeller lokaler Build sind vorhanden.
**Diese Version ist noch nicht für den Mac App Store freigegeben:** Der freie Zugriff auf fremde
Fenster kollidiert mit Sandbox-Beschränkungen. Voraussetzungen, Quellen und verbleibende
Schritte sind in [docs/RELEASING.md](docs/RELEASING.md) beschrieben.
Eine App-Store-Zulassung wird nicht zugesagt.

Die alte Rust-CLI bleibt als eigenständiger Entwicklungshelfer erhalten:

    cargo build --release

Die SwiftUI-App verwendet die CLI nicht.

## Projektstruktur

| Pfad | Inhalt |
| --- | --- |
| `MacApp/` | SwiftUI-App, Fensterverwaltung und Übersetzungen |
| `Tests/` | Swift-Tests für Kernlogik, Einstellungen und Automatik |
| `Tools/` | Icon-Erstellung und Vorschau |
| `src/` | Optionale Rust-CLI |
| `docs/RELEASING.md` | Hinweise zur Veröffentlichung |

## Mitwirken

Fehlerberichte bitte mit macOS-Version, Prozessor (Apple Silicon/Intel),
Reproduktionsschritten und erwartetem Verhalten erstellen.
Bei Änderungen `bash test-app.sh` und `bash build-app.sh` ausführen;
für CLI-Änderungen zusätzlich `cargo test --locked`.
GitHub Actions prüft Swift-Tests, den universellen App-Build und die Rust-CLI.

## Lizenz

[MIT](LICENSE).
