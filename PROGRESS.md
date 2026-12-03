# Terminal Layout – Fortschritt

## Abgeschlossen

- 2026-12-03: Zusätzlicher Modus „2 Terminals links · GitHub rechts“ in nativer Menüleiste und Haupt-GUI. Öffnet GitHub-Remote des gewählten Ordners in neuem Browser-Tab, bevorzugt origin, erkennt SSH/HTTPS und Unterordner; ohne GitHub-Remote normales Browserlayout. Vorhandene Tabs und sämtliche bisherigen Modi erhalten.
- Native macOS-Menüleiste; randlose Ordner-Eingabe direkt an der angeklickten Menüposition.
- Ordner-Vorschläge, Ausblenden bei vollständigem Ordner, Klick/Tab vervollständigt, Enter startet genau einmal.
- 2/4 neue Terminals, korrektes Arbeitsverzeichnis, automatische Aktivierung gebräuchlicher venv-Namen.
- Sauberer zsh-Prompt ohne Login-/Startausgaben und venv-Präfix; Benutzer/Rechner/Ordner rechts.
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

- 2026-12-03: GitHub-Erweiterung implementiert, getestet und als Universal-App signiert. Isolierter Safari-Live-Test bestätigt neuen GitHub-Tab, unveränderten ursprünglichen Tab und korrekte rechte Anordnung; bisherige Browserlayouts ebenfalls bestanden.
- Zusätzlicher Live-Test hat eine reale Kennungsänderung beim neuen VS-Code-Fenster aufgedeckt und die Korrektur bestätigt: VS Code verwendet durchgehend seine stabile AX-Identität. GUI-Testbericht: passed=true, folderVerified=true, existingEditorsUnchanged=true, settledFrame=(726,42,702,789).
- Abschließende Regressionstests und Universal-Build nach Korrektur des Diagnosebefehls und der Erfolgsmeldung bestanden; Signatur außerhalb der Sandbox gültig geprüft.
- Zusätzlicher GUI-Test für einen frisch geöffneten VS-Code-Testordner bestanden: Ordnername, dauerhaft rechte Position und unveränderte vorhandene Editorfenster bestätigt; eigenes Testfenster geschlossen.
- Finale Universal-App mit beständiger Signatur normal geladen; tatsächliche Position auch nach dem Neustart unabhängig exakt bestätigt.
- Normaler Betrieb ohne Diagnose-Startargumente und ohne laufende Debug-Statusprotokollierung hergestellt.

## Offene Aufgaben

- Keine offenen Implementierungs- oder Testaufgaben für die GitHub-Erweiterung.

## Bekannte Probleme und Grenzen

- Kein neuer Blocker bekannt; VS-Code-Platzierung ist jetzt live bestätigt.
- macOS-Freigaben werden ausschließlich vom Benutzer erteilt. CLI-Vertrauensabfragen allein beweisen nicht den GUI-Status.
- Nicht jedes Verhalten ist für jede Browser-/Monitor-Konfiguration live geprüft. Safari und der vorhandene VS-Code-Arbeitsbereich wurden real getestet.
- Beide Prozessorarchitekturen sind gebaut; Intel wurde auf diesem Apple-Silicon-Mac nicht physisch getestet.
- Aktualisierte normale GUI am 2026-12-03 zuletzt PID 12912, trusted=true; vor künftigen Prozessaktionen erneut prüfen.
- Vorhandene Benutzeränderungen im schmutzigen Git-Stand bleiben erhalten.

## Testergebnisse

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
