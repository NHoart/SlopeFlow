# ⛷️ SlopeFlow

**Dein Skitag. Deine Daten. Dein iPhone.**

SlopeFlow ist eine native iOS-App zum Aufzeichnen und Auswerten von Skiabfahrten. Die App zeichnet deine GPS-Spur auf, zeigt deine Geschwindigkeit und Fahrzeit an und hilft dir, Fahrten auf derselben Piste zu vergleichen. Die Aufzeichnung und Auswertung funktionieren auch ohne Internetverbindung.

> SlopeFlow ist ein selbst entwickeltes Projekt und keine offizielle Navigations- oder Sicherheits-App. Bediene dein iPhone ausschließlich im sicheren Stand.

## Funktionen

| Bereich | Was SlopeFlow bietet |
| --- | --- |
| GPS-Aufzeichnung | Route, Geschwindigkeit, Höhe und Abfahrtsstrecke |
| Fahrzeitanalyse | Geschätzte Bewegungszeit ohne bestätigte Stopps, Liftfahrten und Wartezeiten |
| Statistik | Tages- und Gesamtübersichten, Höchst- und Durchschnittsgeschwindigkeit, Höhenmeter und geschätzte Kurven |
| Pistenverwaltung | Eigene Pisten speichern, Fahrten automatisch oder manuell zuordnen und vergleichen |
| Routenansicht | Farbiger Geschwindigkeitsverlauf, markierte Stopps und optionale Satellitenansicht |
| 2D- und 3D-Pistenprofil | Geschätzte Pistenfläche und drehbares Höhenrelief aus GPS-Messungen |
| Bedienung mit Handschuhen | 5-Sekunden-Countdown, Startton, Siri-Kurzbefehle und Unterstützung für „Auf Rückseite tippen“ |
| Sperrbildschirm | Live-Aktivität mit Start-/Stopp-Möglichkeiten im Skitagmodus, soweit iOS dies zulässt |
| Datenschutz | Lokale Speicherung, kein Konto in der App, keine Analyse-SDKs und keine eigenen Cloud-Dienste |

## Installation auf deinem iPhone

SlopeFlow wird aktuell als Xcode-Projekt bereitgestellt, nicht über den App Store.

### 1. Voraussetzungen

- Ein Mac mit **Xcode** und einem iOS-SDK, das die Version deines iPhones unterstützt.
- Ein iPhone mit **iOS 17 oder neuer**.
- Ein Apple Account (ein kostenloses Personal Team genügt für persönliche Gerätetests).
- Ein USB-Kabel zur ersten Verbindung; spätere Installationen können bei eingerichteter drahtloser Xcode-Verbindung auch kabellos erfolgen.

### 2. Projekt herunterladen

Öffne das Terminal auf deinem Mac und führe diese Befehle aus:

```bash
git clone https://github.com/NHoart/SlopeFlow.git
cd SlopeFlow
open SkiApp.xcodeproj
```

Alternativ kannst du auf GitHub unter **Code → Download ZIP** den Quellcode herunterladen, entpacken und die Datei `SkiApp.xcodeproj` öffnen.

### 3. Apple Account und Signierung einrichten

1. Öffne in Xcode **Xcode → Settings → Accounts** (je nach Version „Apple Accounts“).
2. Melde dich mit deinem Apple Account an.
3. Wähle im Projektnavigator das Projekt **SkiApp** und dann das Target **SkiApp**.
4. Öffne **Signing & Capabilities** und aktiviere **Automatically manage signing**.
5. Wähle dein eigenes **Personal Team**.
6. Ändere bei Bedarf den Bundle Identifier auf eine eigene eindeutige ID, beispielsweise `com.deinname.SlopeFlow`.
7. Wiederhole die Signierung für das Target **RecordingWidget**. Dessen Bundle Identifier muss mit der App-ID beginnen, z. B. `com.deinname.SlopeFlow.RecordingWidget`.

Der persönliche Apple-Entwicklervorgang und die Zertifikate gehören dir; es werden keine Signaturschlüssel aus diesem Repository benötigt.

### 4. iPhone verbinden und Entwicklermodus aktivieren

1. Verbinde dein entsperrtes iPhone mit dem Mac.
2. Bestätige gegebenenfalls „Diesem Computer vertrauen“ auf deinem iPhone.
3. Wähle in Xcode oben das Scheme **SkiApp** und dein iPhone als Ausführungsziel.
4. Falls verlangt, aktiviere auf dem iPhone unter **Einstellungen → Datenschutz & Sicherheit → Entwicklermodus** den Entwicklermodus.
5. Starte das iPhone gegebenenfalls neu und bestätige die Aktivierung.

[Offizielle Apple-Anleitung zum Entwicklermodus](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

### 5. App installieren und starten

Drücke in Xcode **⌘R** (Product → Run). Xcode baut und signiert die App und installiert sie auf dem ausgewählten iPhone. Anschließend findest du **SlopeFlow** auf deinem Home-Bildschirm.

Erlaube der App beim ersten Start den Standortzugriff „Beim Verwenden der App“ und aktiviere den genauen Standort, damit GPS-Aufzeichnungen möglich sind.

Wenn Xcode einen Signing-Fehler meldet, überprüfe erneut, ob beide Targets dasselbe Team und jeweils eine eindeutige Bundle-ID verwenden.

### 6. Updates und kostenlose Signierung

Bei einem kostenlosen Apple Personal Team sind die Test-Installationen in der Regel nur sieben Tage gültig. App und Widget haben eigene Profile und können daher unterschiedliche Ablaufdaten haben. Installiere bei Ablauf einfach erneut über Xcode.

**Wichtig:** Lösche SlopeFlow dazu nicht. Verwende für ein Update dieselbe Bundle-ID und dasselbe Team, damit dein bisheriger lokaler Datenbestand beim Installieren erhalten bleibt.

[Apple: Gerätebuilds installieren](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Apple: Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account)

## SlopeFlow benutzen

### Abfahrt aufzeichnen

1. Öffne den Tab **Aufnahme** und warte im sicheren Stand auf brauchbaren GPS-Empfang.
2. Tippe auf **Start**. Ein Countdown von fünf Sekunden gibt dir Zeit, das iPhone zu verstauen.
3. Fahre Ski und lass SlopeFlow im Hintergrund aufzeichnen.
4. Halte am Ende im sicheren Stand an und tippe auf **Stopp**.
5. Öffne **Meine Fahrten**, um die Route, Messwerte und Fahrtdetails anzusehen.

Die Fahrzeit bezeichnet die geschätzte Zeit in Bewegung auf der Abfahrt, nicht die gesamte Zeit zwischen Start und Stopp.

### Pisten vergleichen und Profile erstellen

Unter **Meine Fahrten → Meine Pisten** kannst du Pisten speichern und Fahrten zuordnen. SlopeFlow versucht, neue Aufnahmen anhand der GPS-Spur automatisch zu erkennen. Bei einer unsicheren Zuordnung kannst du eine Piste selbst auswählen.

Mit mehreren vergleichbaren Fahrten wird die geschätzte Pistenfläche aussagekräftiger. Die **2D-Draufsicht** und das **3D-Pistenrelief** nutzen lokal gespeicherte GPS- und Höhendaten. Ein Relief benötigt genügend glaubwürdige Höhenmessungen; es ist keine amtliche Pistenkarte.

### Statistik

Der Tab **Statistik** zeigt Zusammenfassungen pro Skitag und über alle gespeicherten Abfahrten. GPS-Lücken können dazu führen, dass Werte nur teilweise messbar sind. Eine belegte unterbrochene Abfahrt zählt als eine Fahrt; fehlende Messwerte werden nicht erfunden.

### Siri, Rückseite und Skitagmodus

In den Einstellungen kannst du den Skitagmodus aktivieren. Die App versucht, eine Live-Aktivität auf dem Sperrbildschirm im vorgesehenen Zeitfenster von 10 bis 16 Uhr anzuzeigen. iOS entscheidet, wann Hintergrundaktivitäten und Authentifizierung möglich sind.

Für Sprachsteuerung kannst du beispielsweise Siri bitten, eine Aufnahme mit SlopeFlow zu starten oder zu stoppen. Für „Auf Rückseite tippen“ wähle den entsprechenden Kurzbefehl unter **Einstellungen → Bedienungshilfen → Tippen → Auf Rückseite tippen** aus.

Je nach iOS-Version, Bildschirmzustand und Standortberechtigung kann die Bedienung eine Entsperrung erfordern.

## Offline-Funktion und Datenschutz

- GPS-Aufzeichnung, gespeicherte Fahrten, Pistenprofile und Statistik funktionieren ohne eigenes Backend.
- Daten bleiben lokal im App-Speicher auf deinem iPhone.
- Die optionale Satellitenansicht verwendet Apple MapKit und benötigt für nicht bereits verfügbare Kartenbilder eine Internetverbindung.
- Das Löschen der App kann auch deine gespeicherten Fahrten löschen. Zurzeit gibt es keine Cloud-Synchronisation.
- GPS kann insbesondere in Tälern, bei schlechtem Empfang oder bei Lücken ungenau sein. Geschwindigkeiten, Kurvenzahlen, Höhenprofile und Pistenflächen sind Schätzungen und keine geeichten Messwerte.

## Technische Details

- **Sprache:** Swift 6
- **Oberfläche:** SwiftUI und Swift Charts
- **Sensoren:** Core Location und Core Motion
- **Sperrbildschirm:** ActivityKit, WidgetKit und App Intents
- **Speicherung:** lokales JSON-Format
- **Abhängigkeiten:** keine externen Swift-Pakete
- **Mindestversion:** iOS 17

Der Quellcode ist in `SkiApp/` nach App, Domain, Tracking, Statistics, Storage und UI gegliedert. Das Widget liegt in `RecordingWidget/`. Die Testtargets befinden sich in `SkiAppTests/` und `SkiAppUITests/`. Mehr zum Aufbau steht in [ARCHITECTURE.md](ARCHITECTURE.md).

## Im Simulator ausführen

Öffne das Scheme **SkiApp** in Xcode, wähle einen installierten iPhone-Simulator und drücke **⌘R**. Für den Simulator ist kein persönliches Signaturprofil erforderlich. Ein echter GPS-Empfang ist dort nicht verfügbar; du kannst aber in Xcode unter **Product → Scheme → Edit Scheme → Run → Arguments** die Argumente `-skiFixture` und `day` ergänzen, um eine Beispielsitzung zu betrachten.

Die Tests können über **Product → Test** (⌘U) ausgeführt werden. Alternativ:

```bash
xcodebuild -project SkiApp.xcodeproj -scheme SkiApp -showdestinations
# Verwende anschließend die ID eines auf deinem Mac verfügbaren Simulators:
xcodebuild -project SkiApp.xcodeproj -scheme SkiApp \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' \
  -jobs 1 -parallel-testing-enabled NO test
```

## Feedback

Wenn du einen Fehler findest oder eine Idee für eine Funktion hast, kannst du ein [Issue auf GitHub](https://github.com/NHoart/SlopeFlow/issues) erstellen. Bitte keine privaten Standortdaten oder vollständigen GPS-Aufzeichnungen in öffentliche Issues hochladen.
