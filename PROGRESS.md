# Terminal Layout – Fortschritt

## Abgeschlossen

- „Larger terminal text“ unterstützt 0–20 Schritte: einheitliche Grenze in GUI, Einstellungsvalidierung und Terminal-Start. Bisherige Werte und Standardwert bleiben erhalten. Echte Starts mit 20 Schritten passen für 1/2/4 Terminals ins Raster.
- Cyber-Terminal-Design: rote Prompt-Markierung und ausschließlich aktueller Ordnername rechts, ohne Benutzer-/Rechnername; im Home-Verzeichnis dessen Name statt ~. Dunkler rot-schwarzer Hintergrund, warme rote Text-/Fettschriftfarbe, roter Cursor, Menlo. Nur neu erzeugte Tabs erhalten das Design, gespeicherte Standardprofile bleiben unverändert. GUI-Vorschau und README angepasst; verwaltete alte Prompts werden mit Sicherung migriert.
- 2026-12-03, Frontend/Projektlayout: kompaktere Kopf-/Statusleiste, Inhaltsbreite maximal 960 Punkte, adaptive Layoutauswahl mit App-Symbolen, Häkchen und VoiceOver-Auswahlzustand. Sichtbar beschrifteter Projektpfad mit Validierung, System-Akzentfarbe, klare Hauptaktion und Tastaturkürzel. Bestehende Einstellungsfunktionen und native Glas-Menüleiste erhalten.
- Neuer „Projekt-Schreibtisch“: genau ein Terminal oben links, Browser/GitHub oben rechts, VS Code unten links, Finder unten rechts. Gleicher Ordner in Terminal/Editor/Finder, bestehende GitHub-Erkennung, unabhängige Fehlermeldungen für fehlende Begleit-Apps. Finder über Launch Services wie open .; keine zusätzliche Finder-Automation nötig. Vier-Terminalstarts und bisherige Modi unverändert verfügbar.
- 2026-12-03: Zusätzlicher Modus „2 Terminals links · GitHub rechts“ in nativer Menüleiste und Haupt-GUI. Öffnet GitHub-Remote des gewählten Ordners in neuem Browser-Tab, bevorzugt origin, erkennt SSH/HTTPS und Unterordner; ohne GitHub-Remote normales Browserlayout. Vorhandene Tabs und sämtliche bisherigen Modi erhalten.
- Native macOS-Menüleiste; randlose Ordner-Eingabe direkt an der angeklickten Menüposition.
- Ordner-Vorschläge, Ausblenden bei vollständigem Ordner, Klick/Tab vervollständigt, Enter startet genau einmal.
- 2/4 neue Terminals, korrektes Arbeitsverzeichnis, automatische Aktivierung gebräuchlicher venv-Namen.
- Sauberer zsh-Prompt ohne Login-/Startausgaben und venv-Präfix; seit Cyber-Design nur der Ordnername rechts.
- Rückgängig per Escape für 3 Sekunden, Ereignisüberwachung nur innerhalb der Frist.
- Browser unter zwei Terminals oder rechts neben zwei links gestapelten Terminals.
- VS Code rechts; ein neues Editorfenster erhält exakt denselben Ordner wie die Terminals.
- Nicht blockierende Dialoge, Menüaktionen erst nach Menüende, begrenzte AX-Zugriffe und Abbruch veralteter Scans.
- Beständige Apple-Signatur; einmalige Sicherheitsmigration pausiert Automatik.
- VS-Code-Wiederherstellung berücksichtigt minimierte Fenster und Vollbild sowie begrenzte Bereitschaftswiederholungen.
- VS Code bleibt auch bei minimierten Projektterminals rechts; unbeteiligte Terminal-/Editorfenster bleiben erhalten.
- Vier Terminals behalten vier Viertel, auch wenn VS Code als Zweier-Modus gewählt ist.
- Einmaliger GUI-Anordnungsauftrag hängt nicht mehr vom Erscheinen des Einstellungsfensters ab.
- Manuelle Anordnungsaufträge gehen beim Abbruch eines älteren Hintergrundscans nicht mehr verloren.
- Stabile AX-Kennung für VS Code auch bei überlappenden Editorfenstern; keine wechselnde Zuordnung durch mehrdeutige CoreGraphics-Geometrie.
- Frischer VS-Code-Start über die echte GUI erfolgreich: Testordner erkannt, rechte Position nach dem Laden stabil, vorhandene Editorfenster unverändert; eigenes Testfenster wieder geschlossen.

## Live bestätigte Fehlerursachen und Korrekturen

- Die echte GUI hat macOS-Bedienungshilfen-Zugriff. Ein separat gestarteter Diagnoseprozess meldete dagegen falsch interpretierte andere TCC-Verantwortlichkeit.
- GUI-Status ist unter window-access.json gespeichert. --check-window-access verwendet jetzt den Bericht der tatsächlich laufenden GUI.
- Minimierte VS-Code-Fenster wurden vom normalen Scan ausgeschlossen; ohne fokussiertes Fenster fehlte die Wiederherstellung.
- Während der Diagnose war zwischenzeitlich browserRight aktiv. Ein veraltetes Code-Protokoll wurde daher nicht erneuert; --arrange-code-once testet eindeutig codeRight.
- Erfolgreicher GUI-Anordnungsversuch: PID 5684, trusted=true, mode=codeRight, moved=1, failed=0. Finale normale GUI nach Neustart: PID 6426, trusted=true.
- VS-Code-Projektfenster 822: vorher (0,30,1440,813), jetzt (726,42,702,789).
- Unabhängige CoreGraphics-Nachmessung: Soll und Ist exakt (726,42,702,789), PASS=true.
- Das andere Editorfenster 40 blieb unverändert und minimiert bei (0,30,720,773).

## Aktuelle Arbeit

- Erweiterung auf 20 Schritte abgeschlossen; Universal-App signiert und normal neu geladen.
- Cyber-Design implementiert und an echten Terminalfenstern geprüft; signierte Universal-App erstellt und normal neu geladen. Layout-/venv-/Undo-Logik erhalten.
- Frontend und neues Projektlayout fertig implementiert; visuelle Prüfung und Regressionen bestanden. Apple HIG Layout/Accessibility als Gestaltungsvorgabe geprüft: https://developer.apple.com/design/human-interface-guidelines/layout und https://developer.apple.com/design/human-interface-guidelines/accessibility.
- 2026-12-03: GitHub-Erweiterung implementiert, getestet und als Universal-App signiert. Isolierter Safari-Live-Test bestätigt neuen GitHub-Tab, unveränderten ursprünglichen Tab und korrekte rechte Anordnung; bisherige Browserlayouts ebenfalls bestanden.
- Zusätzlicher Live-Test hat eine reale Kennungsänderung beim neuen VS-Code-Fenster aufgedeckt und die Korrektur bestätigt: VS Code verwendet durchgehend seine stabile AX-Identität. GUI-Testbericht: passed=true, folderVerified=true, existingEditorsUnchanged=true, settledFrame=(726,42,702,789).
- Abschließende Regressionstests und Universal-Build nach Korrektur des Diagnosebefehls und der Erfolgsmeldung bestanden; Signatur außerhalb der Sandbox gültig geprüft.
- Zusätzlicher GUI-Test für einen frisch geöffneten VS-Code-Testordner bestanden: Ordnername, dauerhaft rechte Position und unveränderte vorhandene Editorfenster bestätigt; eigenes Testfenster geschlossen.
- Finale Universal-App mit beständiger Signatur normal geladen; tatsächliche Position auch nach dem Neustart unabhängig exakt bestätigt.
- Normaler Betrieb ohne Diagnose-Startargumente und ohne laufende Debug-Statusprotokollierung hergestellt.

## Offene Aufgaben

- Keine offenen Implementierungs- oder Testschritte für die erhöhte Schriftgrenze.

## Bekannte Probleme und Grenzen

- Kein neuer Blocker bekannt; VS-Code-Platzierung ist jetzt live bestätigt.
- macOS-Freigaben werden ausschließlich vom Benutzer erteilt. CLI-Vertrauensabfragen allein beweisen nicht den GUI-Status.
- Nicht jedes Verhalten ist für jede Browser-/Monitor-Konfiguration live geprüft. Safari und der vorhandene VS-Code-Arbeitsbereich wurden real getestet.
- Beide Prozessorarchitekturen sind gebaut; Intel wurde auf diesem Apple-Silicon-Mac nicht physisch getestet.
- Aktualisierte normale GUI nach Erweiterung der Schriftgrenze zuletzt PID 18825, trusted=true; Cyber-Prompt erhalten. Vor künftigen Prozessaktionen erneut prüfen.
- Vorhandene Benutzeränderungen im schmutzigen Git-Stand bleiben erhalten.

## Testergebnisse

- Schriftgrenze 20: 168 Core-Prüfungen, Model-Integration und 54 Automation-Prüfungen bestanden. Speichern/Neuladen von 20 sowie Begrenzung auf 0–20 geprüft.
- Live 1/2/4 Terminalfenster mit 20 Schritten: tatsächliche Schriftgröße entspricht Basis +40 pt, sauberes Raster, Cyber-Farben, Ordner-Prompt und aktive .venv bestätigt. Gespeichertes Standardprofil unverändert; Testfenster geschlossen. Signierter Universal-Build erfolgreich.
- Cyber-Design: 165 Core-Prüfungen, Model-Integration und 54 Automation-Prüfungen bestanden. Echte zsh-Prüfungen bestätigen nur den Ordnernamen im Home-Verzeichnis sowie unveränderte Leerzeichen/Prozentzeichen in Ordnernamen.
- Live 1/2/4 Terminals: rote Text-/Fett-/Cursorfarben, dunkler Hintergrund und Menlo per Terminal-API geprüft; gespeichertes Standardprofil vor/nach unverändert. Einzelner sauberer Ordner-Prompt und aktive .venv bestätigt; eigene Testfenster gezielt geschlossen.
- Universal-App arm64/x86_64 gültig signiert; git diff --check ohne Befund.
- Frontend/Projektlayout: 161 Core-Prüfungen, Model-Integration und 54 Automation-Prüfungen bestanden. Neue Regressionen: feste vier App-Slots, unveränderte fremde Editor-/Finderfenster, geschlossenes/fehlendes Projekt-Editorfenster, pausierte Automatik und vier Terminals trotz Projektmodus.
- Eigene UI-Vorschauen bei 710/800/1440 Punkten Breite, Hell/Dunkel und arabischer RTL-Darstellung visuell geprüft; keine abgeschnittenen Auswahltexte oder Bedienelemente. Vorschaudateien unter .test-build/workspace-*.png; keine Desktopaufnahme.
- Live: zehn echte Menü-/Ordneraktionen für 1/2/4 Terminals; jeweilige Terminalstarts mit aktivierter .venv, Pfad mit Apostroph/Leerzeichen und einzelnem sauberem Prompt bestanden. Alle eigenen Testfenster geschlossen.
- Finder-GUI-Test: passed=true, folderVerified=true, tatsächlicher rechter unterer Rahmen (726,443,702,389).
- VS-Code-GUI-Test im neuen linken unteren Viertel: passed=true, folderVerified=true, existingEditorsUnchanged=true, Rahmen (12,442.5,702,388.5). Eigenes Testfenster geschlossen.
- Bisherige Safari-Modi browserBelow/browserRight/githubRight samt GitHub-Tab und Erhalt des ursprünglichen Tabs erneut live bestanden.
- Finaler Universal-Build arm64/x86_64 samt gültiger beständiger Signatur abgeschlossen; git diff --check ohne Befund.
- 2026-12-03: 159 Core-Prüfungen, Model-Integration und 48 Automation-Prüfungen bestanden. Neue Fälle: URL-Normalisierung ohne Zugangsdaten, fremde Hosts ignorieren, fehlender Remote/kein Repository, origin-Vorrang, GitHub-Fallback, Unterordner und Pfade mit Leerzeichen/Apostroph sowie unveränderte unbeteiligte Fenster.
- 2026-12-03: Live-Safari browserBelow/browserRight/githubRight bestanden; GitHub-Tab und Erhalt des ursprünglichen Tabs überprüft. Eigene Testfenster geschlossen. Universal-Build arm64/x86_64 erfolgreich.
- 2026-12-03: Finale Signatur valid on disk / satisfies its Designated Requirement; App normal neu geladen, GUI-Freigabe true, git diff --check ohne Befund. Bestehende Layoutauswahl unverändert.
- Finaler Lauf nach der Kennungskorrektur: 136 Core-Prüfungen, Model-Integration und 47 Automation-Prüfungen bestanden.
- Finaler Universal-Build nach sämtlichen Änderungen (arm64/x86_64) und Apple-Signatur erfolgreich geprüft: valid on disk, satisfies its Designated Requirement.
- Live: zehn echte Ordner-Menüaktionen inklusive Vervollständigung/Enter; 2-/4-Terminalstarts samt venv und sauberem Prompt; beide Safari-Anordnungen bestanden.
- VS-Code-Raster unabhängig über CoreGraphics exakt nachgemessen, auch nach normalem Neustart der fertigen App: Soll=Ist=(726,42,702,789).
- Frischer VS-Code-Start über die GUI: passed=true, folderVerified=true, existingEditorsUnchanged=true; Position nach dem Laden mehrfach bestätigt und Testfenster anschließend geschlossen.
- Finale GUI meldet GUI Accessibility: true. Abschließende Prozessmomentaufnahme: 0,8 % CPU, ruhender Status.
- git diff --check ohne Befund. Isolierte Live-Prüfungen in README.md dokumentiert.
- Zusätzliche Regressionen: vier Terminals im VS-Code-Modus und Editor rechts bei fehlenden/minimierten Projektterminals.
- Diagnoseprotokolle liegen unter ~/Library/Application Support/com.rastafari.terminallayout/ und werden nicht hochgeladen.

## Nächster konkreter Schritt

Reguläre Nutzung der bereits laufenden App. Falls ein neues reproduzierbares Problem auftritt, dessen konkreten Menüablauf untersuchen; bestätigte Implementierungen erhalten.
