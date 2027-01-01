# SlopeFlow für iPhone

SlopeFlow zeichnet einen Skitag lokal auf. Nach der Fahrt zeigt sie die Route, Höhe, Geschwindigkeit und Abschnitte jeder Sitzung sowie die Auswertung pro Tag. Dafür braucht die App weder Internet noch ein Konto.

**Nur im sicheren Stand bedienen.** Vor der Fahrt starten, das iPhone verstauen und erst im Stand wieder herausnehmen. Die Anzeige dient der nachträglichen Auswertung. Sie ist keine Navigationshilfe oder verlässliche Geschwindigkeitsmessung.

## Projekt öffnen

Dieses Repository enthält den Quellcode von SlopeFlow. Das gemeinsame Scheme heißt `SkiApp`. Ziel ist **iOS 17.0 oder neuer**. Du brauchst einen Mac mit Xcode, Swift 6 und einem passenden iOS-SDK. Für die Abnahme standen Xcode 27.3 und die Simulator-Runtime iOS 27.3 zur Verfügung. iOS 17 selbst wurde nicht ausgeführt.

```sh
cd SlopeFlow
open SkiApp.xcodeproj
```

**Schnellstart im Simulator.** Wähle in Xcode neben dem Scheme einen installierten iPhone-Simulator und dann **Product → Run** (⌘R). Ein persönliches Signing-Team ist dafür unnötig. Ohne simulierte Position kann die GPS-Suche erfolglos bleiben. Zum Erkunden einer gespeicherten Sitzung kannst du im Debug-Scheme unter **Run → Arguments → Arguments Passed On Launch** die beiden Argumente `-skiFixture` und `day` eintragen. Das Beispiel bleibt im Arbeitsspeicher. Deaktiviere beide Argumente vor einem normalen Start. Für die GPS-Prüfung mit Systemdialog siehe unten.

## Manuell auf einem eigenen iPhone installieren

1. Prüfe, dass Xcode die iOS-Version des iPhones unterstützt. Verbinde das entsperrte iPhone per Kabel mit deinem Mac. Bestätige eine Kopplung nur für deinen eigenen Rechner.
2. Melde dich bei Bedarf unter **Xcode → Settings → Apple Accounts** mit deinem eigenen Apple Account (Apple-ID) an. Für persönliche Gerätetests genügt ein kostenloses **Personal Team**. Eine Anmeldung für ein kostenpflichtiges Programm ist dafür nicht nötig. Xcode kann zum Einrichten der Signierung Internet benötigen. [Personal Team bei Apple](https://developer.apple.com/help/account/basics/about-your-developer-account)
3. Wähle für **SkiApp** und **RecordingWidget** unter **Signing & Capabilities** dasselbe Personal Team und automatische Signierung. Nutze für eigene Gerätebuilds eindeutige Bundle-IDs und behalte sie für spätere Updates bei. Eine andere App-ID verwendet einen eigenen Datenbereich.
4. Wähle das physische iPhone als Ziel aus. Falls Xcode den **Entwicklermodus** verlangt, entscheide selbst nach Lesen des Sicherheitshinweises. Die Option erscheint nach Beginn der Kopplung unter **Einstellungen → Datenschutz & Sicherheit → Entwicklermodus**. Zur Aktivierung sind Neustart und Bestätigung auf dem iPhone nötig. [Apple zum Entwicklermodus](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
5. Starte **Product → Run**. Prüfe anschließend den Start über das App-Symbol ohne Debugger. Das kostenlose Profil läuft nach sieben Tagen ab. Baue und installiere dann erneut mit demselben Team und derselben ID. Lösche die App dafür nicht, sonst können die lokalen Sitzungen verloren gehen. [Apple zur Installation](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Fristen für Personal Teams](https://developer.apple.com/help/account/basics/about-your-developer-account)

## Einen Skitag aufzeichnen

1. **Aufnahme → Start** im Freien antippen. Beim Start, Fortsetzen oder Einschalten des Skitagmodus fragt die App bei Bedarf nach dem Standort. Wähle „Beim Verwenden der App“ und für brauchbare Messungen den genauen Standort. Bei Ablehnung bleibt die Aufnahme aus. Prüfe bei Bedarf in iOS die Ortungsdienste für SlopeFlow.
2. Nach der Freigabe zählt SlopeFlow von **5 bis 1**. Du kannst dein iPhone jetzt einstecken. Mit **Abbrechen** bleibt der Verlauf unverändert. Lass die App möglichst bis zum Start geöffnet. Bei Sperre oder App-Wechsel kann iOS die Vorbereitung unterbrechen. Prüfe dann im Stand, ob **Aufnahme läuft** erscheint. Bei einem Abbruch erneut auf **Start** tippen.
3. Ein kurzer Doppelton bestätigt den Aufnahmestart. Je nach Stummmodus, Lautstärke und Hintergrundzustand kann er ausbleiben. Warte im Stand auf **GPS-Signal vorhanden**. Die Aufnahmedauer läuft auch während der Suche. „–“ steht für einen fehlenden Messwert. Die **Live-Route** zeigt die bisherige Spur mit Norden oben. Eine erkannte Pause beendet die Aufzeichnung nicht.
4. **Stopp** auf dem Dashboard oder in der Live-Route speichert die Sitzung und beendet die Standortmessung. Unter **Letzte Fahrt** siehst du die geschätzte Fahrzeit, die Aufnahmedauer sowie die bestätigte Höchstgeschwindigkeit und den Durchschnitt der Abfahrten, auch nach einem Neustart. Mit **Start** kannst du direkt wieder aufnehmen. Bei einem Schreibfehler Speicherplatz prüfen und **Speichern wiederholen** wählen.
5. **Meine Fahrten → Sitzungen** zeigt Details mit GPS-Spur, Kurven und Auswertung. Unter **Abschnitte seit Beginn** eine Zeile antippen und Abfahrt, Lift, Pause oder Unbekannt wählen. **Zurücksetzen** entfernt die manuelle Zuordnung. Messpunkte bleiben erhalten. **Meine Fahrten → Tage** zeigt die neu berechneten Summen.
6. Nach einem unerwarteten Ende bietet SlopeFlow **Fortsetzen**, **Am letzten Speicherpunkt beenden** oder **Sitzung verwerfen** an. Beim Öffnen startet keine neue Messung. Fortsetzen beginnt sofort ein getrenntes Teilstück ohne Countdown oder Startton.
7. Zum Löschen nach Abschluss **Details → Sitzung löschen** oder **Einstellungen → Alle Sitzungen löschen** wählen und bestätigen. Das Löschen ist endgültig. In den Einstellungen kannst du außerdem zwischen System, Hell und Dunkel wechseln. Das blaue Farbthema passt sich an: Eisblau im Hellmodus, Navyblau im Dunkelmodus. Stopp, Fehler und Löschen bleiben rot.

### Skitagmodus auf dem Sperrbildschirm

Aktiviere **Einstellungen → Skitagmodus**. Erlaube den Standort beim Verwenden der App und die Live-Aktivitäten. Die Karte ist täglich von **10:00 bis 16:00 Uhr Ortszeit** vorgesehen. Zwischen den Fahrten bleibt GPS aus.

- Tippe im Stand auf **START**, entsperre das iPhone bei Bedarf und warte den Countdown ab. Fehlt im Hintergrund ein frisches GPS-Signal, öffne SlopeFlow und tippe dort auf **Start**. Alternativ kannst du den lokalen Kurzbefehl **Aufnahme starten** nutzen.
- **STOPP** speichert die Fahrt und gibt die Karte für den nächsten Start frei. Offene Pistenfragen bleiben gespeichert. Du kannst sie beim nächsten Öffnen beantworten.
- Um 16 Uhr und beim Ausschalten des Modus endet die Bereitschaft. Eine laufende Fahrt kannst du weiterhin stoppen. Ein noch laufender Karten-Countdown startet nach 16 Uhr keine Fahrt mehr.
- Ab iOS 26 plant SlopeFlow lokal den nächsten Termin. Das System kann die App anhalten, eine Karte entfernen oder länger anzeigen. Die Planung wiederholt sich nur, wenn SlopeFlow erneut ausgeführt wird. Prüfe den nächsten Termin in den Einstellungen. Auf älteren Systemen oder wenn die Karte fehlt, öffne SlopeFlow ab 10 Uhr. [Apple zur lokalen Planung](https://developer.apple.com/documentation/activitykit/activity/request(attributes:content:pushtype:style:alertconfiguration:start:))

### Auf dem Sperrbildschirm stoppen

Starte wie gewohnt in SlopeFlow oder per Kurzbefehl. Erlaube beim ersten Mal die Live-Aktivitäten für SlopeFlow. Auf dem iPhone 13 Pro erscheint die Karte auf dem Sperrbildschirm. Im Countdown kannst du **Abbrechen** wählen. Sobald die Aufnahme läuft, tippe im Stand auf **STOPP**. Die Fahrzeit zeigt die letzte GPS-Schätzung für Bewegung bergab und kann mit etwas Verzögerung erscheinen. Die Karte enthält keine Pisten- oder Ortsangaben.

- Bei geschlossenem Schloss erst per Face ID oder Code entsperren. [Apple zur Bedienung von Live-Aktivitäten](https://developer.apple.com/documentation/WidgetKit/Adding-interactivity-to-widgets-and-Live-Activities)
- Außerhalb der Skitagbereitschaft verschwindet die Karte nach erfolgreichem Speichern. Bei **Nicht gespeichert** freien Speicher prüfen und **Erneut sichern** wählen. Bei **Unterbrochen** oder unklarem Status SlopeFlow öffnen und die Aufnahme prüfen.
- Wegwischen beendet nur die Anzeige. Falls die Karte fehlt, nutze **Stopp** in der App. iOS begrenzt die aktive Anzeige auf acht Stunden. Die Aufnahme funktioniert unabhängig davon. [Apple zu ActivityKit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)

### Siri und Rückseite tippen

Öffne SlopeFlow nach der Installation und teste den Start im Stand. Erlaube den Standort beim Verwenden der App. Sage bei deutscher Siri **„Aufnahme mit SlopeFlow starten“** oder **„Aufnahme mit SlopeFlow stoppen“**. Die Spracherkennung von Siri kann Internet benötigen.

Für den lokalen Kurzbefehl reicht eine Aktion. Die Zuweisung erfolgt einmalig auf dem iPhone.

1. In **Kurzbefehle → +** bei Bedarf **Bearbeiten** wählen. Die Aktion **SlopeFlow Aufnahme umschalten** suchen, hinzufügen und den Kurzbefehl als **Skitag** speichern.
2. Unter **Einstellungen → Bedienungshilfen → Tippen → Auf Rückseite tippen → Dreimal tippen** den Kurzbefehl **Skitag** wählen. Nur du kannst diese Systemzuweisung vornehmen. Die Anleitung findest du auch in **SlopeFlow → Einstellungen → Siri und Rückseite tippen**.

Dreimal tippen startet den Countdown, während der fünf Sekunden bricht es ihn ab. Auch der Siri-Stopp bricht den Countdown ab. Bei laufender Aufnahme speichern beide die Fahrt, auch während einer erkannten Pause. Warte nach Abbruch oder Stopp zwei Sekunden, bevor du mit der Geste neu startest. Eine wiederhergestellte Sitzung braucht deine Entscheidung in der App.

Die Aktionen öffnen SlopeFlow. iOS kann vorher eine Freigabe oder das Entsperren verlangen. Der Doppelton bestätigt erst den Aufnahmestart. Im Vordergrund fordert die App dafür Erfolgshaptik an, bei Abbruch eine Warnung und nach dem Speichern einen einzelnen kräftigen Impuls. Ton und Haptik können ausbleiben. Prüfe bei Unsicherheit im Stand die Anzeige in der App.

### Welche Zeit zählt?

Drücke **Start** in Ruhe, verstaue das Handy und drücke unten erst im Stand **Stopp**. Die **Fahrzeit** schätzt die Zeit in Bewegung auf den als Abfahrt erkannten oder von dir zugeordneten Abschnitten. Warten am Anfang und Ende, bestätigte Stopps, Liftfahrten und GPS-Lücken zählen nicht mit. Die **Aufnahmedauer** beginnt erst nach dem Countdown und umfasst ab dann auch Wartezeiten. Während der Vorbereitung verwirft die App alle GPS-Punkte. Die Zeitangaben an der Spur und bei der Abschnittskorrektur beziehen sich weiterhin auf den Aufnahmebeginn.

Bei genauem Standort und erkannter Abfahrt zeigt das Dashboard schon während der Aufnahme eine GPS-Schätzung. Sie kann verzögert erscheinen und sich mit weiteren Messungen ändern. Nach Stopp wertet die App die ganze Spur aus. Sie berechnet auch ältere Fahrten aus den gespeicherten Punkten neu. „–“ bedeutet, dass keine Fahrzeit ermittelt werden konnte.

### Geschätzte Kurven pro Abfahrt

Nach dem **Stopp** zeigt **Letzte Fahrt** die geschätzte Kurvenzahl. Bei mehreren Abfahrten stehen die Einzelwerte unter den Aufnahmetasten. Unter **Meine Fahrten → Sitzungen → Details** findest du sie mit der Zeit seit Sitzungsbeginn. Eine Änderung unter **Abschnitte seit Beginn** aktualisiert die Schätzung auch für ältere Aufnahmen.

Die App wertet die gespeicherten GPS-Punkte offline aus. Sie zählt deutliche Bögen in der geglätteten Spur der als Abfahrt markierten Abschnitte. Ein Links- und ein anschließender Rechtsbogen zählen zusammen als zwei Kurven. Lift, Pause und unbekannte Abschnitte bleiben außen vor.

- **0** bedeutet, dass die auswertbare Spur keine deutliche Kurve zeigt.
- **Teilwert 5** bedeutet zum Beispiel, dass die App fünf Kurven in den auswertbaren Teilen erkennt. Bei einer GPS-Lücke, einem unklaren Bogen oder einer fehlenden Einzelschätzung bleibt die Gesamtsumme offen. Die App rechnet fehlende Strecken nie hoch. Ins Pistenprofil fließen nur vollständige Kurvenschätzungen ein.
- **–** bedeutet, dass die Daten für eine Schätzung nicht ausreichen. Das gilt auch, wenn auf einer lückenhaften Spur kein eindeutiger Bogen zu erkennen ist.

Auch ältere Fahrten werden beim Öffnen neu ausgewertet. Das verändert die gespeicherten Messpunkte nicht. Ein einzelner ungenauer Punkt kann jetzt die Schätzung in seiner Umgebung einschränken, während erkennbare Kurven davor und danach erhalten bleiben.

Während einer Aufnahme kann das iPhone zusätzlich Gyroskop und Beschleunigungssensor nutzen. Stimmen Drehung und Bewegung mit einem schwächeren GPS-Bogen überein, kann er in die Schätzung einfließen. Ein Hinweis nach dem Stopp und in den Details zeigt, wenn das passiert ist. Trage das iPhone möglichst fest in einer Tasche. Bei fehlendem Zugriff oder ungeeigneten Bewegungsdaten gilt wie bei älteren Aufnahmen die GPS-Schätzung. GPS-Lücken bleiben offen.

Gespeichert wird lokal höchstens ein gerundeter Drehwinkel pro GPS-Intervall. Die Rohmessungen bleiben nur kurz im Arbeitsspeicher. Bei längeren Pausen ruht die Bewegungserfassung. Sie endet mit der Aufnahme. Die zusätzliche Sensorverwendung kann die Akkulaufzeit verkürzen.

Die Spur kann enge, schnelle oder flache Schwünge verfehlen. Ein Bogen der Piste selbst kann als Kurve zählen. GPS-Fehler und abgeschnittene Kurven an Abschnittsgrenzen können die Zahl verändern. Die Genauigkeit auf Schnee ist noch nicht geprüft.

## Eigene Pisten

1. **Meine Fahrten → Sitzungen → Details → Als neue Piste speichern** öffnet die Namenseingabe. Wähle einen eigenen Namen mit 1–60 Zeichen. Leerzeichen an den Rändern und Groß-/Kleinschreibung unterscheiden keine Namen. „Ohne Piste“ ist reserviert. Die App speichert die gesamte GPS-Spur einschließlich getrennter Teilstücke und ordnet die Fahrt der neuen Piste zu. Dazu braucht sie mindestens ein zusammenhängendes Stück mit gemessener Bewegung.
2. Sobald du eine Piste gespeichert hast, ist unter **Aufnahme → Nächste Fahrt** jeweils **Automatisch erkennen** voreingestellt. Tippe einfach auf **Start**. Erst nach **Stopp** vergleicht die App deine Abfahrt auf dem iPhone mit deinen gespeicherten GPS-Spuren. Du kannst vor dem Start auch eine bestimmte Piste oder **Ohne Piste** wählen. Beides schaltet die Automatik für diese Fahrt aus. Beim Fortsetzen bleibt deine Wahl erhalten.
3. Ein Treffer erscheint unter **Letzte Fahrt** und in den **Details** als **Automatisch geschätzt**. Tippe im Stand darauf und wähle bei Bedarf die richtige Piste oder **Ohne Piste**. Jede Fahrt lässt sich auch später in den **Details** zuordnen. Frühere Fahrten und Korrekturen bleiben beim Öffnen unverändert.
4. Wenn die Automatik keine eindeutige Piste findet, fragt SlopeFlow nach dem Speichern **Welche Piste war das?** Wähle im Stand eine gespeicherte Piste, **Neue Piste** oder **Ohne Piste**. Dafür braucht die App eine auswertbare GPS-Abfahrt mit gemessener Bewegung. Nach einem Stopp im Hintergrund erscheint die Frage beim nächsten Öffnen. Bei einer vorausgewählten Piste oder **Ohne Piste** entfällt sie.
5. Mit **Nächste Aufnahme starten** kannst du sofort weiter aufzeichnen. Offene Fragen bleiben auch nach einem Neustart erhalten. Beantworte sie später anhand der angezeigten Startzeiten, die älteste zuerst.
6. Über **Einstellungen → Meine Pisten** kannst du Pisten suchen, umbenennen oder einzeln löschen. Beim Umbenennen bleiben alle Zuordnungen erhalten. **Piste löschen** entfernt ihre Referenzspur und löst die Zuordnungen auf. Alle Fahrten bleiben erhalten.

**Sitzung löschen** und **Alle Sitzungen löschen** lassen separat gespeicherte GPS-Spuren bestehen. Um auch diese Spuren zu entfernen, lösche die jeweiligen Pisten unter **Meine Pisten**.

### Wann erkennt die App eine Piste?

Zeichne am besten eine einzelne Abfahrt mit ähnlichem Start und Ziel wie die gespeicherte Spur auf. Die App braucht mindestens 150 gemessene Abfahrtsmeter, eine durchgehende GPS-Spur und eine klare Fahrtrichtung. Bei unklarer Zuordnung bleibt die Fahrt bis zu deiner Wahl ohne Piste. Das kann etwa bei GPS-Aussetzern, längeren gemeinsamen Abschnitten mehrerer Pisten, einer Liftfahrt in derselben Aufnahme oder nach Wiederherstellung passieren.

Auch ein Treffer kann falsch sein. GPS-Versatz und sehr nahe Parallelwege lassen sich allein aus den Positionen nicht zuverlässig unterscheiden. Enthält die gespeicherte Spur nur einen Teil der Piste, kann die App die fehlende Strecke nicht erkennen. Die Schwellen sind mit simulierten Fahrten geprüft. Die Trefferquote auf Schnee ist unbekannt. Die Erkennung dient der nachträglichen Zuordnung und eignet sich nicht zur Navigation.

### Was ist für meine Piste typisch?

Öffne nach dem Stopp im sicheren Stand **Meine Fahrten → Meine Pisten → gewünschte Piste → Pistenprofil**. Die App zeigt, wie viele zugeordnete Aufnahmen sie berücksichtigt. Klappe das Profil auf, um die Werte und die Gründe für ausgeschlossene Aufnahmen zu sehen. Nach einer neuen Fahrt, Korrektur, Umzuordnung oder Löschung berechnet die App das Profil automatisch neu.

Eine Aufnahme kann mehrere Abfahrten zum Profil beitragen. Erkennt die App dazwischen einen Lift mit belegtem Aufstieg, prüft sie die Abfahrten einzeln und vergleicht ihre Verläufe. Bei zwei passenden Abfahrten in einer Aufnahme zählt sie zwei Abfahrten und eine Aufnahme. Der Lift und ein erkennbarer langsamer Rückweg bergauf bleiben außen vor. Eine GPS-Lücke beim Warten am Ziel muss die vorherige Abfahrt nicht entwerten.

Auch ältere zugeordnete Fahrten und kurze Abfahrten mit einzelnen ungenauen GPS-Punkten können zum Profil beitragen. Die App prüft Start, Ziel und den Verlauf in Fahrtrichtung. Wer mehr Kurven fährt, kann auf derselben Piste eine längere Strecke zurücklegen. Getrennte oder widersprüchliche Verläufe können die ganze Aufnahme ausschließen. Am besten zeichnest du jede Abfahrt einzeln von einem ähnlichen Start bis zu einem ähnlichen Ziel auf. Ohne vermessene Pistenränder kann die App weder die Vollständigkeit garantieren noch nahe beieinanderliegende Wege sicher unterscheiden. Die Auswertung läuft lokal und ändert die gespeicherten Fahrten nicht.

Eine einzelne Abfahrt liefert ein **vorläufiges** Profil. Das gilt auch bei unsicheren Grenzen, etwa wenn die ursprüngliche Aufnahme gelöscht wurde und nur ein Teil der Referenzspur passt. Ohne passende Abfahrt ist das Profil **nicht verfügbar**.

**Teilweise gemessen** bedeutet, dass die App nur belegte Abschnitte auswertet. Eine Zeitabdeckung von 90 % heißt zum Beispiel, dass bei 54 gemessenen Fahrsekunden weitere 6 Sekunden ungeklärt sind. Daraus lässt sich keine fehlende Strecke ableiten. Erkannte Pausen zählen nicht mit. Teilspuren tragen dort zur geschätzten Pistenfläche bei, wo Messungen vorliegen. Bei zu wenigen sicheren Bewegungsmessungen bleibt nur der Verlauf.

Sobald vollständige Abfahrten vorliegen, stützen nur diese die Kennzahlen. Sonst zeigt die App vorläufige Teilwerte für die gemessene Bewegung. Bessere GPS-Genauigkeit und höhere Zeitabdeckung erhalten dabei mehr Gewicht. Höhenverlust und Kurvenzahl für die ganze Abfahrt bleiben bei Lücken offen.

- Fahrzeit in Minuten und Sekunden, Strecke in Metern, Höhenverlust in Höhenmetern (Hm) und geschätzte Kurvenzahl sind jeweils der Median der verfügbaren Werte. Bei gleich gewichteten Fahrten und gerader Anzahl gilt das Mittel der beiden mittleren Werte. Die Anzeige rundet auf ganze Sekunden, Meter und Kurven.
- Der Durchschnitt in km/h verwendet die Summe der Abfahrtsmeter geteilt durch die Summe der Fahrsekunden, multipliziert mit 3,6. Längere Fahrzeiten zählen entsprechend stärker.
- Unter jedem Wert steht, wie viele Abfahrten ihn stützen. Bei lückenhafter Höhenmessung oder unsicherer Kurvenschätzung kann diese Zahl kleiner sein. „–“ steht für einen fehlenden Wert. 0 Kurven bedeutet, dass auf einer auswertbaren Spur kein deutlicher Bogen erkannt wurde.

### Wie verläuft die Piste von oben?

Öffne im Stand **Meine Fahrten → Meine Pisten → gewünschte Piste → Pistenprofil → Draufsicht**. In der Offline-Ansicht ist Norden oben. Der Balken gibt den Maßstab an. Die Zahl der Abfahrten entspricht der Auswahl im Profil. Die gespeicherte Referenz zählt nie zusätzlich.

Die blaue **geschätzte Pistenfläche** folgt dem Verlauf deiner passenden Abfahrten. Die App bestimmt die Breite an vielen kurzen Querschnitten und ergänzt an beiden Seiten bis zu 6 m Rand. Bei nur einer Fahrt oder deckungsgleichen Spuren zeigt der schmale Streifen nur den ungefähren Verlauf. Die tatsächliche Breite ist unbekannt. An unklaren Abzweigungen und Messlücken können getrennte Teilflächen entstehen. Mit **Einzelspuren anzeigen** blendest du die GPS-Spuren ein. Gründe für ausgeschlossene Aufnahmen findest du im Profil.

Die Darstellung entsteht offline aus deinen Aufnahmen und wird bei Änderungen neu berechnet. GPS-Fehler und nahe Parallelwege können das Bild verzerren. Es zeigt keine offiziellen Pistenränder und eignet sich weder zur Navigation noch zur Einschätzung der Sicherheit.

### Geschätztes GPS-Pistenrelief in 3D

Öffne im Stand **Meine Fahrten → Meine Pisten → gewünschte Piste → 3D-Pistenrelief**. Ziehe quer zum Drehen oder auf und ab zum Neigen. Wähle **Schieben** zum Verschieben. Zoome mit zwei Fingern oder den Lupen. Der Doppelpfeil stellt die Gesamtansicht wieder her. **Höhe ×1** verwendet denselben Metermaßstab wie die horizontalen Achsen. ×2 und ×4 betonen das Gefälle. Alle Höhenangaben bleiben unverändert.

Das Relief entsteht vollständig offline aus den vergleichbaren Abfahrten des Pistenprofils. Eine Fahrt liefert eine erste Schätzung. Die Fläche verwendet dieselben geschätzten Ränder wie die Draufsicht. Die Höhe jedes Querschnitts ergibt sich aus den passenden GPS-Höhen. Die App bildet keine Querneigung ab. Der Schatten zeigt die Lage auf dem horizontalen Raster. GPS-Fehler, unterschiedliche Linienwahl und Höhenversatz können das Modell verzerren. Es zeigt keine offiziellen Pistenränder oder Gelände außerhalb deiner Spuren.

Die Prozentangabe beschreibt den Anteil der Strecke mit nutzbaren, zusammenhängenden Höhenwerten. Lücken bleiben offen, solange keine andere geeignete Fahrt sie abdeckt. Fehlende Endhöhen erscheinen als „–“. Bei weniger als 30 % Abdeckung oder weniger als 5 m Gefälle zwischen erster und letzter nutzbarer Stelle bleibt die **2D-Draufsicht** verfügbar. Ohne vergleichbare GPS-Spur kann auch sie keinen Verlauf zeigen.

### Fahrten vergleichen

Unter **Meine Fahrten → Meine Pisten** eine Piste wählen. Die Liste zeigt abgeschlossene Sitzungen mit Startzeit und Fahrzeit, neueste zuerst. Tippe auf eine Fahrt für Details und ihre gespeicherte GPS-Spur. Auch **Pistenverlauf** unter der letzten Fahrt und in den Sitzungsdetails öffnet die zugeordnete Piste.

Nach der Aufnahme im sicheren Stand **Fahrten vergleichen** wählen. Fahrt A ist die zuvor geöffnete oder die neueste Fahrt, B die neueste andere Fahrt. Bei mehr als zwei Fahrten kannst du über das jeweilige Datum die Auswahl ändern. Verglichen werden die Abfahrtsabschnitte der gesamten Sitzungen. Die Zuordnung zu einer Piste begrenzt die Auswertung nicht räumlich. GPS-Lücken bleiben offen. Beide Spuren werden einzeln eingepasst und können unterschiedliche Maßstäbe haben.

### Satellitenbild einblenden

Öffne **Meine Fahrten → Sitzung → GPS-Route** oder unter **Meine Pisten** die **Draufsicht** im Pistenprofil, **Markierungen** oder **Fahrten vergleichen**. Über jeder Spur kannst du zwischen **Offline** und **Satellit** wählen. Die Live-Route bleibt offline. Im Vergleich kannst du beide Ansichten unabhängig einstellen.

**Satellit** benötigt Internet. Ziehe die Karte zum Verschieben und verwende zwei Finger zum Zoomen und Drehen. **Ganze Strecke zeigen** richtet die Ansicht wieder nach Norden aus. Stopps, Messpunktregler, Markierungen und die Auswahl der Einzelspuren funktionieren wie in der Offline-Ansicht. Auch wenn keine Bilder laden, kannst du jederzeit **Offline** wählen. Satellitenbilder können älter sein oder vom aktuellen Schnee- und Pistenverlauf abweichen.

### Tempo auf der GPS-Spur ablesen

In den **Details** einer gespeicherten Sitzung und im **Vergleich** zeigt die gesamte Spur das gemessene Tempo, auch bei Liftfahrten und Pausen. Die Farben gehen stufenlos ineinander über. Für jede Fahrt gilt dieselbe Skala in km/h.

| Rot | Orange | Gelb | Grün | Grau |
| --- | --- | --- | --- | --- |
| 0 | 20 | 40 | ab 60 | Messwert fehlt |

Mit dem Regler unter der Spur gehst du die GPS-Punkte in zeitlicher Reihenfolge durch. Der Ring markiert die Position. Für VoiceOver stellt der Regler die Punktnummer und das Tempo bereit. Auch über 60 km/h siehst du den Messwert als Zahl. Bei einem einzelnen Punkt erscheint der Wert direkt ohne Regler. Gemessener Stillstand entspricht 0,0 km/h. Fehlt das Tempo an einem Ende einer Verbindung, ist diese grau. Bei einer GPS-Lücke fehlt die Verbindung ganz.

Die Farben beschreiben Messwerte und sagen nichts über die Sicherheit aus. Die Live-Route bleibt blau. Die separat gespeicherte Referenzspur einer Piste enthält nur Positionen.

## Statistik für einen Tag oder alle Fahrten

Öffne im Stand **Statistik**. Mit den Pfeilen oder über das Datum wechselst du zwischen gespeicherten Skitagen. Unter **Meine Fahrten → Tage** öffnest du den jeweiligen Tag direkt. **Alle Fahrten** fasst die abgeschlossenen Aufnahmen zusammen, auch ohne Piste. Die Balken zeigen wahlweise Strecke, Höhenverlust oder Fahrzeit pro Abfahrt oder Skitag.

Innerhalb einer Aufnahme zählen getrennte Abfahrtsabschnitte zusammen, bis ein Liftaufstieg belegt ist. Eine GPS-Lücke allein startet keine zweite Abfahrt. Ohne aufgezeichneten Aufstieg können mehrere Abfahrten in einer Aufnahme daher wie eine einzige aussehen. Die App wertet auch frühere Aufnahmen lokal neu aus. Die Originaldaten bleiben unverändert.

**Teilwert** bedeutet, dass nur ein Teil gemessen wurde. Beispielsweise kann die GPS-Spur eine Abfahrtsstrecke belegen, während nur wenige Sekunden die strengeren Anforderungen für die Fahrzeit erfüllen. Der Schnitt bezieht sich dann ausschließlich auf diese Sekunden und die dazugehörigen Meter. Bei fehlender Schätzung erscheint **–**. Im Pistenprofil können manuell zugeordnete Teilspuren sichtbar sein, auch wenn sie für typische Werte zu ungenau sind.

## Was die Werte bedeuten

- Die Aufnahmedauer umfasst Pausen und die Suche nach GPS. Unterbrechungen durch Beenden und Fortsetzen oder Berechtigungsverlust werden abgezogen. Die Abfahrtsstrecke bleibt die Summe der gefilterten Meter aller Abfahrten. Der Schnitt verwendet nur die Meter aus den für die Fahrzeit berücksichtigten Intervallen. Abstieg zählt bei Abfahrten, Aufstieg beim Lift.
- Für die Fahrzeit dürfen zwei Messungen höchstens vier Sekunden auseinanderliegen und ihre horizontale Unsicherheit höchstens 12 m betragen. In einer durchgehenden Abfahrt zählt die Zeit vom ersten bis zum letzten erkennbaren Bewegungsintervall. Bestätigter Stillstand zwischen mindestens vier genauen GPS-Punkten über mindestens drei Sekunden entfällt. Ein einzelner Nullwert reicht dafür nicht. Sehr langsames Gleiten, kurze Stopps und GPS-Drift bleiben schwer zu unterscheiden. Bei schlechtem Empfang kann die Fahrzeit zu kurz ausfallen.
- Der Tag richtet sich nach der Zeitzone bei Sitzungsbeginn. Die App teilt Intervalle an Mitternacht zeitanteilig auf und zählt die Abfahrt am Starttag. Ein einzelner GPS-Punkt reicht für eine Abschnittsauswertung nicht aus.
- Die App verwirft unter anderem Messungen älter als fünf Sekunden, Positionen mit mehr als 25 m horizontaler Unsicherheit und unplausible Sprünge. Nach mehr als zehn Sekunden ohne gültige Position bleibt eine Lücke. Die Offline-Spur hat keinen Kartenhintergrund. Die App ergänzt keine Punkte über Lücken.
- Momentangeschwindigkeit stammt aus Core Location. Zulässig sind 0 bis 55 m/s mit höchstens 3 m/s Unsicherheit und plausibler Positionsänderung. Die bestätigte Spitze ist der höchste Median dreier aufeinanderfolgender gültiger Abfahrtswerte in höchstens fünf Sekunden mit höchstens 3 m/s Spannweite. Einzelne Spitzen können in der Kurve erscheinen, ohne als Maximum zu zählen.
- Kleine Ortsänderungen und Höhenrauschen werden gefiltert. Für Höhenmeter nutzt die App drei Höhenwerte und eine Mindeständerung von 3 m. Für Lift und Abfahrt sucht sie in 15-Sekunden-Fenstern nach mindestens 2 m/s mittlerer Bewegung und mindestens 6 m gleichgerichteter Höhenänderung. Für eine Pause braucht es mindestens zwölf Sekunden ohne Distanzzuwachs bei gültigem Tempo unter 0,8 m/s. Zwei aufeinanderfolgende Fenster müssen übereinstimmen. Kurze, flache oder verrauschte Abschnitte können unbekannt bleiben oder falsch zugeordnet werden.

## Datenschutz, Speicher und Energie

Koordinaten, Zeiten, Höhe, Tempo, Messgenauigkeit, Lücken und Korrekturen gehören zur Sitzung. SlopeFlow legt pro Sitzung eine JSON-Datei unter `Library/Application Support/SkiApp/v1/` im App-Container an. Der Pistenkatalog unter `Pistes/catalog.json` in diesem Verzeichnis enthält die Namen und GPS-Koordinaten der Referenzspuren ohne Zeit- oder Tempodaten. Das gesamte Verzeichnis ist von Backups ausgeschlossen. iOS-Dateischutz erlaubt nach dem ersten Entsperren weitere Schreibvorgänge bei gesperrtem Display. Es gibt keine eigene Cloud-Sicherung oder Telemetrie. Erst wenn du **Satellit** wählst, lädt Apple Karten über MapKit Bilder für die angezeigte Region. Der Ausschnitt kann Rückschlüsse auf den Ort zulassen. SlopeFlow zeichnet die Spuren und Markierungen lokal darüber, lädt keine Routendateien hoch und fragt für die Karte keinen aktuellen Standort ab. Wer Zugriff auf die Daten hat, kann Bewegungsprofile erkennen. Behandle auch Screenshots und Testberichte entsprechend vertraulich.

Beim Start, im laufenden Betrieb ungefähr alle fünf Sekunden, beim Hintergrundwechsel, bei Unterbrechung und beim Stopp wird gespeichert. Bei einem Abbruch können noch ungesicherte Punkte fehlen. Jeder Speicherpunkt prüft die vorige Datei und schreibt die ganze Sitzung neu. Die Historie lädt alle Sitzungen vollständig. Schreibaufwand, Speicherplatz und Arbeitsspeicherbedarf wachsen daher mit der Datenmenge. Beschädigte Dateien bleiben erhalten und können das Laden blockieren.

Während der Aufnahme nutzt Core Location das Fitness-Profil mit hoher Genauigkeit, ohne Mindestabstand oder automatische Pause. Das benötigt auch im Stillstand Energie. Nach dem Stopp enden Standortupdates und Aufnahmetimer. SlopeFlow fordert keine dauerhafte Standortberechtigung an. Hintergrundortung ist konfiguriert. Ob iOS durchgehend Messungen liefert, muss am Gerät geprüft werden. Nach einem erzwungenen Prozessende ist keine laufende Aufzeichnung zu erwarten.

## Aufbau und Prüfnachweise

| Pfad | Inhalt |
| --- | --- |
| `SkiApp/App`, `SkiApp/Domain` | Einstieg, Zustand, Aufnahmeablauf, Modelle und Protokolle |
| `SkiApp/Tracking`, `Config/Info.plist` | Core Location, GPS-Filter, Berechtigungszweck und Hintergrundmodus |
| `SkiApp/Storage`, `SkiApp/Statistics` | Dateispeicher, Abschnittserkennung und Auswertung |
| `SkiApp/UI`, `SkiApp/Assets.xcassets` | SwiftUI, Offline-Route, optionale MapKit-Satellitenansicht, Swift Charts und App-Symbol |
| `SkiApp/Fixtures`, `SkiAppTests`, `SkiAppUITests` | Debug-Beispiele, Unit-, Integrations- und UI-Tests |

[Architektur und Messregeln](ARCHITECTURE.md) · [Prüfplan](PLAN.md) · [Verbindlicher Teststatus mit Commits und Ergebnissen](STATUS.md)

### Build und Tests im Simulator

Die folgenden Blöcke in derselben zsh-Sitzung ausführen. Die Geräte werden neu angelegt, damit Tests nur eigene Beispiele löschen. Verwende ausschließlich diese Testgeräte. Die genannten IDs für Modell und Runtime setzen iOS 27.3 voraus. Bei einer anderen lokalen Runtime die Kennung anhand der Ausgabe anpassen. Bei Fehlern vor dem nächsten Schritt zuerst das jeweilige Ergebnis prüfen.

```sh
cd SlopeFlow
xcodebuild -version
xcodebuild -list -project SkiApp.xcodeproj
xcrun simctl list runtimes
xcrun simctl list devicetypes
D=$(mktemp -d /tmp/SkiApp-G.XXXXXXXX)
RT=com.apple.CoreSimulator.SimRuntime.iOS-27-3
SIM=$(xcrun simctl create SkiApp-G-18 com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro "$RT")
SMALL=$(xcrun simctl create SkiApp-G-13 com.apple.CoreSimulator.SimDeviceType.iPhone-13-Pro "$RT")
ID=local.noah.SkiApp  # Bei geänderter Bundle-ID hier ebenfalls anpassen
xcrun simctl bootstatus "$SIM" -b
echo "$D" "$SIM" "$SMALL"

skiRun() {
  local name=$1 cfg=$2
  shift 2
  xcodebuild -project SkiApp.xcodeproj -scheme SkiApp -configuration "$cfg" \
    -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath "$D/DD" \
    -parallel-testing-enabled NO -resultBundlePath "$D/$name.xcresult" "$@"
}
skiRun debug Debug clean build &&
skiRun release Release build &&
skiRun allFinal Debug test
xcrun xcresulttool get test-results summary --path "$D/allFinal.xcresult"
```

Bei der ursprünglichen Abnahme umfasste der Lauf 57 Unit- und Integrationstests sowie acht UI-Tests. Ein zusätzlicher UI-Test prüft die dunklen Details und Einstellungen des blauen Themes; die vier aktualisierten DisplayTests sind separat erfolgreich ausgeführt worden. Dazu gehört `IntegrationTests/testEventReplayOfflineFileRoundTripAndDeletion`. Er blockiert HTTP und HTTPS über einen URLProtocol-Testadapter und prüft GPS-Testdaten mit Signalausfall, Dateispeicherung, erneutes Laden und Löschen. Das schaltet weder alle Netzwerkdienste des Betriebssystems noch den Mac offline. `BaseUITests` prüft Wiederherstellung und Löschung. `CorrectionTests` prüft eine Änderung und deren Rücknahme über Prozessneustarts. `LongSessionTests` protokolliert die Größe und Schreibzeit synthetischer Sitzungen. Die Tests simulieren keine mehrstündige Akkulast.

**Speichermessung im Debug-Simulator** auf einem iPhone 18 Pro mit iOS 27.3. Ein Durchlauf von `LongSessionTests/testFourHourCheckpointAndRestart` mit einem synthetischen Punkt pro Sekunde und unveränderter Position ergab folgende Werte.

| Messpunkte | JSON-Datei | Erneut schreiben | Neu laden und vergleichen |
| ---: | ---: | ---: | ---: |
| 3.601 | 921.994 Byte | 36 ms | 16 ms |
| 14.401 | 3.686.794 Byte | 144 ms | 65 ms |

Die Zeitangaben sind gerundete Einzelmessungen. Der Test erzeugt die Punkte direkt, schreibt je Größe zweimal und öffnet die Datei über eine neue Speicherinstanz. Er prüft die vollständige Übereinstimmung und löscht danach nur diese Testdatei. Die Werte hängen von Punktinhalt, Maschine und Auslastung ab. Sie geben weder ein Speicherlimit noch die Laufzeit auf einem iPhone an.

### Phase AD auf einem iPhone 13 Pro prüfen

Für diese Prüfung genügt ein einzelner iPhone-13-Pro-Testsimulator. In der Funktion `skiRun` oben `SIM` auf dessen Kennung setzen und ein eigenes Ergebnisverzeichnis `D` verwenden. Nur die folgenden Aufrufe ausführen.

```sh
skiRun AD-Debug Debug build-for-testing &&
skiRun AD-Tests Debug test-without-building -only-testing:SkiAppTests \
  -only-testing:SkiAppUITests/TurnSummaryTests -only-testing:SkiAppUITests/PisteProfileUITests &&
skiRun AD-Release Release build
```

- **Aufnahme → Start → Live-Route → Stopp.** Der Debug-Replay mit `-skiTestStore <neue UUID> -skiTestPartialTurns` hat 61 GPS-Punkte und sechs Bögen. Beim dritten Bogen liegt ein Punkt mit 12 m Unsicherheit. Erwartet wird „Kurven (geschätzt) · Teilwert 5“. Nach Neustart mit derselben Testablage ohne Replay unter **Meine Fahrten → Sitzung** auch „Abfahrt 1 · Teilwert 5“ prüfen. Kein Bewegungshinweis, keine Hochrechnung.
- **Meine Fahrten → Meine Pisten → Kurz → Pistenprofil.** `-skiFixture shortProfile` liefert neun synthetische Aufnahmen mit zehn Teilabfahrten, darunter zwei mit Lift dazwischen. Die Anzahl der Abfahrten auch in der Draufsicht prüfen. Die angegebenen Sekunden und Meter decken nur belegte Bewegung ab.
- **Meine Fahrten → Meine Pisten → West → Pistenprofil.** `-skiFixture partialProfile` liefert sechs synthetische Teilspuren auf „West“. 90–96 % Zeitabdeckung, fehlende Gesamtzahl für Kurven und offene Lücken in Relief und Draufsicht prüfen. `MotionTurnTests` prüft zusätzlich, dass selbst bei vollständiger Fahrzeit ein Teilwert für Kurven aus dem Median herausbleibt.
- **Grenzen.** `TurnEstimatorTests` prüft u. a. 3–12 s lange Bögen, wechselnde Messabstände, Ausreißer, schnelle Fahrten, Gerade und Rauschen. `MotionTurnTests` und `MotionWindowTests` vergleichen passende, fehlende, zeitlich versetzte und unplausible Sensordaten. Für die Feldprüfung alte Sitzungen mit der Karte vergleichen und bei neuen Abfahrten unabhängig gezählte Schwünge, Trageposition und GPS-Ausfälle festhalten. Die Beispiele messen keine Trefferquote im Schnee.

### App Intents im Simulator prüfen

`RecordingCommandTests` und `ShortcutGuideTests` gehören zum normalen Lauf. Der separate Systemtest steuert den deutschen Kurzbefehle-Editor unter iOS 27.3. Er legt dort Kurzbefehle und in SlopeFlow Testfahrten an und setzt vor den Tests die Standortberechtigung der Simulator-App zurück. Nur auf einem eigenen leeren Simulator mit installierter App und ohne offene Sitzung ausführen. Die Tests rufen Start, Stopp und Umschalten über die Kurzbefehle-App auf und beantworten den Standortdialog mit Zustimmung oder Ablehnung. Die Spracherkennung und das physische Dreifachtippen bleiben Geräteprüfungen.

```sh
skiRun intents Debug test CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS="-D SKI_SHORTCUT_CHECK" \
  -only-testing:SkiAppUITests/ShortcutSystemTests
xcrun xcresulttool get test-results summary --path "$D/intents.xcresult"
```

Im gebauten `SkiApp.app/Metadata.appintents` enthält `extract.actionsdata` drei Aktionen und zwei App Shortcuts. In `root.ssu.yaml` lassen sich die Sprachvorlagen für `de` und die Ersetzung des App-Namens durch SlopeFlow prüfen.

### Echte iOS-Dialoge und simulierte GPS-Positionen

Die Fälle einzeln auf einem leeren Testsimulator starten. Für den letzten Fall das zweite Terminal wie unten beschrieben vorbereiten. Die Tests bedienen die Dialoge in Deutsch oder Englisch und verwenden die normale App-Ablage. Die Testklasse ist nur mit dem zusätzlichen Compiler-Flag verfügbar.

```sh
skiSystem() {
  xcrun simctl privacy "$SIM" reset location "$ID" || return 1
  skiRun "$1" Debug test 'OTHER_SWIFT_FLAGS=$(inherited) -D SKI_SYSTEM_CHECK' \
    "-only-testing:SkiAppUITests/SystemLocationTests/$2"
}
skiSystem deny testDeny
# Während des Countdowns zum Home-Bildschirm wechseln und nach zehn Sekunden die Laufzeit prüfen
xcrun simctl location "$SIM" start --speed=8 --interval=1 47.000,11.000 47.005,11.000 47.010,11.000
skiSystem countdown testAllowAndStartWhileBackgrounded
xcrun simctl location "$SIM" clear
# Mit vorbereitetem zweiten Terminal
skiSystem allow testAllowAndRecord
```

Setze im zweiten Terminal `SIM` auf dieselbe Simulator-UUID. Führe die folgenden Befehle **einzeln** aus, sobald die jeweilige Meldung im ersten Terminal erscheint.

```sh
skiTrack() {
  xcrun simctl location "$SIM" start --speed=8 --interval=1 \
    47.0000,11.0000 47.0030,11.0000 47.0060,11.0000
}
# Bei „Start simulated route“
skiTrack
# Bei „Clear simulated route“ nach der Hintergrundphase
xcrun simctl location "$SIM" clear
# Bei „Simulate after stop“ sofort erneut starten
skiTrack
# Nach Testende
xcrun simctl location "$SIM" clear
```

Beim Öffnen soll kein Dialog erscheinen. Erst Start löst die Anfrage aus. Bei Ablehnung bleibt die Aufnahme aus, nach Erlaubnis lässt sich die Live-Route öffnen. Nach Signalverlust und Stopp muss die Punktzahl trotz erneuter Simulation über den Neustart hinweg gleich bleiben. Der Test löscht die Sitzung und prüft den leeren Verlauf erneut nach Neustart. Höhe, Genauigkeit und Geschwindigkeit werden getrennt mit festen Rohdaten getestet.

Für den zusätzlichen Dateivergleich im zweiten Terminal beim ersten Start der Simulation den Pfad setzen. Während „Background checkpoints“ zweimal mit einigen Sekunden Abstand die Punktzahl vergleichen. Bei „Simulate after stop“ direkt nach `skiTrack` die letzten drei Zeilen ausführen, bevor der Test die Sitzung löscht.

```sh
ID=local.noah.SkiApp  # Dieselbe Bundle-ID wie im ersten Terminal
DB="$(xcrun simctl get_app_container "$SIM" "$ID" data)/Library/Application Support/SkiApp/v1"
# Zweimal im Hintergrund
plutil -extract session.points raw -o - "$DB"/*.json
# Nach Stopp und erneutem Start der simulierten Route
shasum -a 256 "$DB"/*.json
sleep 8
shasum -a 256 "$DB"/*.json
```

Der Dateihash muss dabei gleich bleiben. Die genaue Anzahl der Punkte hängt vom Zeitpunkt der Simulation und vom Simulator ab.

### Zweite Bildschirmgröße und Sichtprüfung

Zurück im ersten Terminal den 18-Pro-Simulator nach Abschluss herunterfahren. Die Tests auf dem 13 Pro nacheinander durchführen und die Anhänge in den Ergebnisbündeln ansehen. `DisplayTests` deckt helle Darstellung, Dunkelmodus mit großer Bedienungshilfenschrift sowie Tagesansicht, Route und Kurven ab.

```sh
xcrun simctl shutdown "$SIM"
xcrun simctl bootstatus "$SMALL" -b
(SIM="$SMALL"; skiRun display13 Debug test -only-testing:SkiAppUITests/DisplayTests)
for run in deny allow display13; do
  xcrun xcresulttool get test-results summary --path "$D/$run.xcresult"
done
open "$D/allFinal.xcresult" "$D/display13.xcresult"
xcrun simctl shutdown "$SMALL"
```

Die Tempolegende der gespeicherten Fahrt wurde im Dunkelmodus auf dem iPhone-13-Pro-Simulator mit großer Bedienungshilfenschrift (Accessibility L) geprüft. Nach dem Scrollen sind die Einheit km/h, der Hinweis „Unbekannt“ und alle vier Skalenwerte vollständig sichtbar. Die Legende kann dabei auf mehrere Zeilen umbrechen. Der Regler ist weiter unten erreichbar.

Bei großer Bedienungshilfenschrift bleiben Start und Timer auf beiden getesteten Größen sichtbar. Für die unteren Messwerte auf dem Dashboard nach oben wischen. In der Live-Route sind Stoppsymbol und Text für besseren Kontrast auf dem roten Hintergrund explizit weiß gestaltet.

Die Ergebnisbündel liegen temporär unter dem ausgegebenen Pfad `$D`. Bei einem neuen Durchlauf ein neues Verzeichnis verwenden. Nur die beiden selbst angelegten Testsimulatoren nach Bedarf in Xcode entfernen.

## Offene Prüfungen am eigenen iPhone

- [ ] Kostenloses Signing und Installation prüfen. App vom Home-Bildschirm ohne Debugger starten und vor dem Skitag prüfen, ob das Profil noch gilt.
- [ ] Im sicheren Stand Standortfreigabe, Start und Stopp prüfen. Nach Stopp und nach Neustart auf ausbleibende weitere Aufzeichnung achten.
- [ ] Eine bekannte, sichere Teststrecke bei gesperrtem Display zurücklegen. Erst im Stand entsperren und Spur, Unterbrechungen, Höhenprofil und Zeit mit einer unabhängigen Referenz vergleichen. Empfangsbedingungen festhalten.
- [ ] Eine eigene Testsitzung ohne WLAN und Mobilfunkdaten aufnehmen, nach Neustart ansehen, korrigieren, zurücksetzen und einzeln löschen. Auf Erreichbarkeit und Sicherheit achten.
- [ ] Bei längerer Aufnahme Start- und Endzeit, Akkustand, Temperaturbedingungen, Bildschirmzeit und freien Speicher erfassen. Erst danach Laufzeit und Hintergrundverhalten beurteilen.
